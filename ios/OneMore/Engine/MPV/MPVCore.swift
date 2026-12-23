import Foundation
import CoreGraphics
import Libmpv

/// Тонкая обёртка над mpv_handle. События читаются на своём потоке. Замок читателей и писателя
/// только не даёт уничтожить дескриптор под вызовом: сами вызовы mpv друг другу не мешают,
/// и долгое чтение свойства не держит главный поток на command().
final class MPVCore: @unchecked Sendable {
    enum Event {
        case property(String, Any?)
        case fileLoaded
        /// Показан первый кадр после открытия или перемотки.
        case restart
        case commandFailed(UInt64, String)
        /// nil: файл закрыт без ошибки.
        case endFile(String?)
        case log(String)
        case shutdown
    }

    private var handle: OpaquePointer?
    private let access = UnsafeMutablePointer<pthread_rwlock_t>.allocate(capacity: 1)
    private let lock = NSLock()
    private var handler: ((Event) -> Void)?
    private var onDestroyed: [() -> Void] = []
    private var destroyed = false

    /// Счётчик живых дескрипторов: проверка, что ничего не утекает.
    static let alive = Counter()

    init?(options: [(String, String)], wid: AnyObject? = nil, log: String = "no",
          observe: [(String, mpv_format)] = [], handler: @escaping (Event) -> Void) {
        pthread_rwlock_init(access, nil)
        guard let h = mpv_create() else { return nil }
        if let wid {
            var pointer = Int64(Int(bitPattern: Unmanaged.passUnretained(wid).toOpaque()))
            mpv_set_option(h, "wid", MPV_FORMAT_INT64, &pointer)
        }
        for (name, value) in options where mpv_set_option_string(h, name, value) < 0 {
            NSLog("mpv: не принята опция %@=%@", name, value)
        }
        mpv_request_log_messages(h, log)
        guard mpv_initialize(h) >= 0 else {
            mpv_terminate_destroy(h)
            return nil
        }
        for (name, format) in observe { mpv_observe_property(h, 0, name, format) }
        handle = h
        self.handler = handler
        Self.alive.add(1)
        // Поток держит core и слой вывода (wid), пока mpv не уничтожен.
        let thread = Thread { [self, wid] in
            eventLoop(h)
            withExtendedLifetime(wid) {}
        }
        thread.name = "app.onemore.mpv-events"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    deinit {
        pthread_rwlock_destroy(access)
        access.deallocate()
    }

    func withHandle<T>(_ body: (OpaquePointer) -> T) -> T? {
        pthread_rwlock_rdlock(access)
        defer { pthread_rwlock_unlock(access) }
        guard let handle else { return nil }
        return body(handle)
    }

    /// Не блокирует: ошибка придёт событием commandFailed с тем же id.
    func command(_ args: [String], id: UInt64 = 0) {
        withHandle { h in
            Self.withCStrings(args) { _ = mpv_command_async(h, id, $0) }
        }
    }

    /// Ждёт ответа mpv: только не с главного потока.
    @discardableResult
    func commandSync(_ args: [String]) -> Int32 {
        withHandle { h in Self.withCStrings(args) { mpv_command(h, $0) } } ?? -1
    }

    func set(_ name: String, _ value: String) {
        command(["set", name, value])
    }

    /// Чтение свойств блокирует: только не с главного потока.
    func string(_ name: String) -> String? {
        withHandle { h -> String? in
            guard let c = mpv_get_property_string(h, name) else { return nil }
            defer { mpv_free(c) }
            return String(cString: c)
        } ?? nil
    }

    func double(_ name: String) -> Double? { string(name).flatMap(Double.init) }

    /// screenshot-raw: сборка MPVKit не умеет сохранять PNG сама. Не с главного потока.
    func screenshot(_ mode: String = "video") -> CGImage? {
        withHandle { handle -> CGImage? in
            let words = [strdup("screenshot-raw"), strdup(mode)]
            defer { words.forEach { free($0) } }
            var args: [UnsafePointer<CChar>?] = words.map { $0.map { UnsafePointer($0) } } + [nil]
            var result = mpv_node()
            guard args.withUnsafeMutableBufferPointer({ mpv_command_ret(handle, $0.baseAddress, &result) }) >= 0 else { return nil }
            defer { mpv_free_node_contents(&result) }
            guard result.format == MPV_FORMAT_NODE_MAP, let map = result.u.list?.pointee else { return nil }
            var width = 0, height = 0, stride = 0, data = Data()
            for i in 0..<Int(map.num) {
                let value = map.values[i]
                switch String(cString: map.keys[i]!) {
                case "w": width = Int(value.u.int64)
                case "h": height = Int(value.u.int64)
                case "stride": stride = Int(value.u.int64)
                case "data":
                    if let bytes = value.u.ba?.pointee { data = Data(bytes: bytes.data, count: bytes.size) }
                default: break
                }
            }
            guard width > 0, height > 0, data.count >= stride * height,
                  let provider = CGDataProvider(data: data as CFData) else { return nil }
            // bgr0: синий в младшем байте, четвёртый не используется.
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } ?? nil
    }

    /// Просит mpv выйти; уничтожает дескриптор поток событий.
    func quit(completion: (() -> Void)? = nil) {
        lock.lock()
        if let completion {
            if destroyed { Self.onMain(completion) } else { onDestroyed.append(completion) }
        }
        lock.unlock()
        command(["quit"])
    }

    /// Не через DispatchQueue.main: при выходе из приложения из блока главной очереди
    /// вложенный цикл ожидания её не разбирает, и выход зависает.
    private static func onMain(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private static func withCStrings<T>(_ args: [String], _ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>) -> T) -> T {
        let copies = args.map { strdup($0) }
        defer { copies.forEach { free($0) } }
        var pointers: [UnsafePointer<CChar>?] = copies.map { $0.map { UnsafePointer($0) } } + [nil]
        return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
    }

    private func eventLoop(_ h: OpaquePointer) {
        while true {
            guard let event = mpv_wait_event(h, -1)?.pointee else { continue }
            switch event.event_id {
            case MPV_EVENT_SHUTDOWN:
                pthread_rwlock_wrlock(access)
                handle = nil
                pthread_rwlock_unlock(access)
                mpv_terminate_destroy(h)
                Self.alive.add(-1)
                handler?(.shutdown)
                handler = nil
                lock.lock()
                destroyed = true
                let waiting = onDestroyed
                onDestroyed = []
                lock.unlock()
                waiting.forEach(Self.onMain)
                return
            case MPV_EVENT_PROPERTY_CHANGE:
                guard let p = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee else { continue }
                var value: Any?
                if let data = p.data {
                    if p.format == MPV_FORMAT_DOUBLE { value = data.assumingMemoryBound(to: Double.self).pointee }
                    if p.format == MPV_FORMAT_STRING {
                        value = data.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee.map { String(cString: $0) }
                    }
                    if p.format == MPV_FORMAT_FLAG { value = data.assumingMemoryBound(to: Int32.self).pointee != 0 }
                }
                handler?(.property(String(cString: p.name), value))
            case MPV_EVENT_FILE_LOADED:
                handler?(.fileLoaded)
            case MPV_EVENT_PLAYBACK_RESTART:
                handler?(.restart)
            case MPV_EVENT_COMMAND_REPLY where event.error < 0:
                handler?(.commandFailed(event.reply_userdata, String(cString: mpv_error_string(event.error))))
            case MPV_EVENT_END_FILE:
                guard let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee else { continue }
                let failed = end.reason == MPV_END_FILE_REASON_ERROR
                handler?(.endFile(failed ? String(cString: mpv_error_string(end.error)) : nil))
            case MPV_EVENT_LOG_MESSAGE:
                guard let m = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee else { continue }
                handler?(.log("[\(String(cString: m.prefix))] \(String(cString: m.level)): \(String(cString: m.text))"))
            default:
                break
            }
        }
    }
}

final class Counter: @unchecked Sendable {
    private var count = 0
    private let lock = NSLock()
    func add(_ delta: Int) { lock.lock(); count += delta; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
