import Combine
import Foundation
import PlayerCore
import Security

/// iCloud-хранилище «ключ — значение».
final class UbiquitousKeyValues: CloudKeyValues {
    let store = NSUbiquitousKeyValueStore.default

    var keys: [String] { Array(store.dictionaryRepresentation.keys) }
    func data(for key: String) -> Data? { store.data(forKey: key) }
    func set(_ data: Data, for key: String) { store.set(data, forKey: key) }
    func remove(_ key: String) { store.removeObject(forKey: key) }
}

/// Связывает память о просмотре с iCloud по переключателю в настройках.
@MainActor
final class CloudPositions {
    /// false у сборки без права на iCloud (обычная ad-hoc): там хранилище осталось бы на этом Mac.
    static var entitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
    }

    private let store: WatchStore
    private let cloud: CloudKeyValues
    private let onChange: () -> Void
    private var on = false
    private var enabledObserver: AnyCancellable?
    private var externalObserver: AnyCancellable?
    /// При споре iCloud оставляет записанное последним, а не самое свежее место. Поэтому при запуске сначала
    /// ждём новостей и только потом отправляем накопленное, иначе старое место затёрло бы новое с другого устройства.
    private let catchUpDelay: Double
    private var catchUp: DispatchWorkItem?

    init(store: WatchStore, cloud: CloudKeyValues, enabled: AnyPublisher<Bool, Never>, onChange: @escaping () -> Void) {
        catchUpDelay = cloud is UbiquitousKeyValues ? 10 : 0
        self.store = store
        self.cloud = cloud
        self.onChange = onChange
        if let real = cloud as? UbiquitousKeyValues {
            externalObserver = NotificationCenter.default
                .publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: real.store)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                    MainActor.assumeIsolated { self?.remoteChanged(reason: reason) }
                }
        }
        // Значение приходит до того, как настройка записана, поэтому берётся из замыкания.
        enabledObserver = enabled.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.apply(on) }
        }
    }

    private func apply(_ on: Bool) {
        self.on = on
        store.cloud = on ? cloud : nil
        if on { refresh() } else { catchUp?.cancel() }
    }

    /// При запуске и когда приложение снова впереди.
    func refresh() {
        guard on else { return }
        catchUp?.cancel()
        synchronize()
        if store.syncCloud(push: catchUpDelay == 0) { onChange() }
        guard catchUpDelay > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                if self?.store.syncCloud() == true { self?.onChange() }
            }
        }
        catchUp = work
        DispatchQueue.main.asyncAfter(deadline: .now() + catchUpDelay, execute: work)
    }

    func remoteChanged(reason: Int? = NSUbiquitousKeyValueStoreServerChange) {
        guard store.cloud != nil, reason != NSUbiquitousKeyValueStoreQuotaViolationChange else { return }
        // После смены учётной записи своё в новую сразу не отправляется.
        store.syncCloud(push: reason != NSUbiquitousKeyValueStoreAccountChange)
        // Даже без изменений в записях могли появиться места для ещё не прочитанных файлов.
        onChange()
    }

    func deletePlaces() {
        CloudSync.removeAll(from: cloud)
        synchronize()
    }

    private func synchronize() {
        (cloud as? UbiquitousKeyValues)?.store.synchronize()
    }
}
