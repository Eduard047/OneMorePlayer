import Combine
import Foundation
import PlayerCore

/// iCloud-хранилище «ключ — значение». Без учётной записи или прав оно молча остаётся на устройстве.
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
    private let store: WatchStore
    private let cloud: CloudKeyValues
    private let settings: AppSettings
    private let onChange: () -> Void
    private var enabledObserver: AnyCancellable?
    private var externalObserver: AnyCancellable?
    /// При споре iCloud оставляет записанное последним, а не самое свежее место. Поэтому при запуске сначала
    /// ждём новостей и только потом отправляем накопленное, иначе старое место затёрло бы новое с другого устройства.
    private let catchUpDelay: Double
    private var catchUp: DispatchWorkItem?

    init(store: WatchStore, cloud: CloudKeyValues, settings: AppSettings, catchUpDelay: Double? = nil,
         onChange: @escaping () -> Void) {
        self.catchUpDelay = catchUpDelay ?? (cloud is UbiquitousKeyValues ? 10 : 0)
        self.store = store
        self.cloud = cloud
        self.settings = settings
        self.onChange = onChange
        settings.deleteCloudPlaces = { [weak self] in self?.deletePlaces() }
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
        enabledObserver = settings.$cloudSync.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.apply(on) }
        }
    }

    private func apply(_ on: Bool) {
        store.cloud = on ? cloud : nil
        refresh(enabled: on)
    }

    /// При запуске и возвращении на экран.
    func refresh() {
        refresh(enabled: settings.cloudSync)
    }

    private func refresh(enabled: Bool) {
        catchUp?.cancel()
        guard enabled else { return }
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

    private func deletePlaces() {
        CloudSync.removeAll(from: cloud)
        synchronize()
    }

    private func synchronize() {
        (cloud as? UbiquitousKeyValues)?.store.synchronize()
    }
}
