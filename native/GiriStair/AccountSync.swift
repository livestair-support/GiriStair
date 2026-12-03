import CloudKit
import Combine
import CryptoKit
import Foundation
import UIKit

// iCloud同期（CloudKit のプライベートデータベース）。
// アプリのデータは「文字のデータ（小さい）」と「写真などのファイル（1つずつ）」に分けて送る。
// ファイルは中身のハッシュを名前にして保存し、iCloudにまだないファイルだけを送る（同じ写真を何度も送らない）。
// 受け取るときも、この端末と中身が違うファイルだけを受け取る。
// アプリ固有の型は使わない（ほかのアプリでも、このファイルをそのまま使えるように）。

// 同期する端末内のファイル。name は端末をまたいで同じになる名前（"image/xxx.jpg" など）
struct AccountSyncFile: Hashable {
    let name: String
    let url: URL
}

struct AccountSyncLocalSnapshot {
    // 文字のデータ（写真などのファイルの中身は入れない）
    let data: Data
    let files: [AccountSyncFile]
    let lastModified: Date?
    let isPristine: Bool
    let deviceName: String
}

// iCloudから受け取った内容
struct AccountSyncReceivedSnapshot {
    let data: Data
    // 書き込むファイル（名前 → 受け取った一時ファイル。この端末と同じ中身のファイルは入らない）
    let changedFiles: [String: URL]
    // iCloudの内容にあるファイルの名前（この端末にあって、ここにないファイルは消してよい）
    let fileNames: Set<String>
}

struct AccountSyncConflict: Identifiable {
    let id = UUID()
    let cloudName: String
    let cloudDate: Date
    let usesCloud: Bool

    var message: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M/d H:mm"
        let source = "\(cloudName)（最終更新 \(formatter.string(from: cloudDate))）"
        if usesCloud {
            return "この端末のデータが\(source)の内容で上書きされます。よろしいですか？"
        }
        return "\(source)のデータが、この端末の内容で上書きされます。よろしいですか？"
    }
}

@MainActor
final class AccountSyncCoordinator: ObservableObject {
    @Published private(set) var isLoggedIn: Bool
    @Published private(set) var isBusy = false
    @Published private(set) var isCheckingConnection = false
    @Published private(set) var isApplying = false
    @Published private(set) var pendingConflict: AccountSyncConflict?
    @Published private(set) var status: String?
    // ログインの途中で、いま何をしているか（設定タブの行に出す）
    @Published private(set) var progressText: String?
    // 最後に iCloud と同じ内容だと確かめた日時
    @Published private(set) var lastSyncedAt: Date?
    // 同期の仕組みを新しくしたため、もう一度オンにする必要がある（前の仕組みでオンにしていた端末）
    @Published private(set) var needsReconnect = false

    let isAvailable: Bool

    private struct Baseline: Codable {
        let account: String
        let revision: String?
        let deletionGeneration: String?
        let localVersion: String
    }

    // この端末で計算した、同期する内容
    private struct PreparedLocal {
        let snapshot: AccountSyncLocalSnapshot
        // ファイルの名前 → 中身のハッシュ（読めなかったファイルは入らない）
        let fileDigests: [String: String]
        let fileSizes: [String: Int64]
        // 文字のデータとファイルの一覧をまとめたハッシュ（iCloudの内容と同じかを比べる）
        let digest: String

        var manifestFiles: [AccountSyncCloud.ManifestFile] {
            snapshot.files.compactMap { file in
                fileDigests[file.name].map {
                    AccountSyncCloud.ManifestFile(name: file.name, digest: $0, size: fileSizes[file.name] ?? 0)
                }
            }
        }
    }

    private let cloudContainerIdentifier: String?
    private lazy var cloud = cloudContainerIdentifier.map { AccountSyncCloud(containerIdentifier: $0) }
    private let defaults: UserDefaults
    private let key: String
    private let storage: AccountSyncStorage
    private var baseline: Baseline?
    private var localVersion: String
    private var localModified: Date?
    private var makeSnapshot: (@MainActor () async throws -> AccountSyncLocalSnapshot)?
    private var applySnapshot: (@MainActor (AccountSyncReceivedSnapshot?) async throws -> Void)?
    private var deviceName: @MainActor () -> String = { UIDevice.current.model }
    private var pendingLogin: (account: String, cloudRevision: String?, localVersion: String)?
    private var cancelConnectionCheck: (() -> Void)?
    private var isActive = false
    private var isWorking = false
    private var session = UUID()
    private var polling: Task<Void, Never>?
    private var scheduledSync: Task<Void, Never>?
    private var backgroundSync: (token: UUID, id: UIBackgroundTaskIdentifier, work: Task<Void, Never>)?

    init(app: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "accountSync.\(app)."
        storage = AccountSyncStorage(app: app)
        let identifier = Bundle.main.object(forInfoDictionaryKey: "AccountSyncCloudContainer") as? String
        cloudContainerIdentifier = identifier
        isAvailable = identifier != nil
        guard isAvailable else {
            isLoggedIn = false
            localVersion = ""
            return
        }
        // 1つのファイルにまとめて送っていた前の仕組みでオンにしていたときは、もう一度オンにしてもらう
        var usedPreviousVersion = false
        if defaults.data(forKey: "\(key)baseline") != nil {
            defaults.removeObject(forKey: "\(key)baseline")
            usedPreviousVersion = true
        }
        let storedBaseline = defaults.data(forKey: "\(key)baseline.v2")
            .flatMap { try? JSONDecoder().decode(Baseline.self, from: $0) }
        baseline = storedBaseline
        isLoggedIn = storedBaseline != nil
        localVersion = defaults.string(forKey: "\(key)localVersion") ?? ""
        localModified = defaults.object(forKey: "\(key)localModified") as? Date
        lastSyncedAt = defaults.object(forKey: "\(key)lastSyncedAt") as? Date
        needsReconnect = usedPreviousVersion && storedBaseline == nil
    }

    func connect(
        snapshot: @escaping @MainActor () async throws -> AccountSyncLocalSnapshot,
        apply: @escaping @MainActor (AccountSyncReceivedSnapshot?) async throws -> Void,
        deviceName: @escaping @MainActor () -> String = { UIDevice.current.model }
    ) {
        makeSnapshot = snapshot
        applySnapshot = apply
        self.deviceName = deviceName
        scheduleSync()
    }

    func setActive(_ active: Bool) {
        isActive = active
        polling?.cancel()
        polling = nil
        if active {
            startPolling()
        } else {
            flushBeforeSuspension()
        }
    }

    func localDidChange() {
        guard isAvailable, !isApplying else { return }
        localVersion = UUID().uuidString
        defaults.set(localVersion, forKey: "\(key)localVersion")
        setLocalModified(Date())
        scheduleSync()
    }

    func beginSignIn() async {
        guard isAvailable, !isLoggedIn else { return }
        guard !isWorking else {
            status = AccountSyncError.notReady.localizedDescription
            return
        }
        guard let cloud else { return }
        isWorking = true
        isBusy = true
        let backgroundTime = AccountSyncBackgroundTime(name: "GiriStair iCloud sign-in")
        defer { isWorking = false; isBusy = false; progressText = nil; backgroundTime.end() }
        status = nil
        progressText = "iCloudに接続しています"
        do {
            let account = try await checkSignInConnection { try await cloud.accountIdentifier() }
            do {
                try await prepareLogin(account: account, cloud: cloud)
            } catch AccountSyncError.cloudChanged {
                try await prepareLogin(account: account, cloud: cloud)
            }
        } catch is CancellationError {
            return
        } catch {
            status = AccountSyncError.message(for: error)
        }
    }

    func cancelSignIn() {
        cancelConnectionCheck?()
        pendingConflict = nil
        pendingLogin = nil
        status = nil
    }

    func confirmSignIn() async {
        guard !isLoggedIn, !isWorking, let conflict = pendingConflict,
              let candidate = pendingLogin, let cloud else { return }
        pendingConflict = nil
        pendingLogin = nil
        isWorking = true
        isBusy = true
        let backgroundTime = AccountSyncBackgroundTime(name: "GiriStair iCloud sign-in")
        defer { isWorking = false; isBusy = false; progressText = nil; backgroundTime.end() }
        progressText = "iCloudの同期データを確認しています"
        do {
            let remote = try await checkSignInConnection {
                try await cloud.checkAccount(candidate.account)
                return try await cloud.latest()
            }
            let version = localVersion
            progressText = "この端末のデータをまとめています"
            let local = try await prepareLocal()
            guard candidate.cloudRevision == remote?.revision,
                  candidate.localVersion == version, version == localVersion else {
                try await prepareLogin(account: candidate.account, cloud: cloud)
                return
            }
            if conflict.usesCloud, let remote {
                try await pull(remote, cloud: cloud, account: candidate.account, localVersion: version, local: local)
                finishLogin(account: candidate.account, remote: remote, version: version)
            } else {
                let updated = try await push(local, version: version, replacing: remote, cloud: cloud, account: candidate.account)
                finishLogin(account: candidate.account, remote: updated, version: version)
            }
        } catch AccountSyncError.cloudChanged {
            do {
                try await prepareLogin(account: candidate.account, cloud: cloud)
            } catch is CancellationError {
                return
            } catch {
                status = AccountSyncError.message(for: error)
            }
        } catch is CancellationError {
            return
        } catch {
            status = AccountSyncError.message(for: error)
        }
    }

    // Only account and metadata reads use this deadline. Uploads and downloads can be large.
    private func checkSignInConnection<Value>(
        _ check: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        isCheckingConnection = true
        defer {
            cancelConnectionCheck = nil
            isCheckingConnection = false
        }
        return try await withCheckedThrowingContinuation { continuation in
            let connection = AccountSyncConnectionCheck(continuation)
            cancelConnectionCheck = { connection.finish(.failure(CancellationError())) }
            connection.request = Task {
                do { connection.finish(.success(try await check())) }
                catch { connection.finish(.failure(error)) }
            }
            connection.deadline = Task {
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
                connection.finish(.failure(AccountSyncError.connectionTimedOut))
            }
        }
    }

    func signOut() {
        guard !isBusy, !isApplying else { return }
        clearSession()
        status = nil
    }

    func deleteAllData() async throws {
        guard let baseline, isLoggedIn, !isBusy, !isApplying, let cloud else {
            throw AccountSyncError.notReady
        }
        isBusy = true
        defer { isBusy = false }
        scheduledSync?.cancel()
        while isWorking {
            try await Task.sleep(for: .milliseconds(100))
        }
        isWorking = true
        defer { isWorking = false }
        let version = localVersion
        try await cloud.checkAccount(baseline.account)
        let remote = try await cloud.latest()
        let previousFiles = storage.knownCloudFiles(for: remote?.revision)
        let deleted = try await cloud.saveManifest(
            core: nil, files: [], replacing: remote, modified: Date(), deviceName: deviceName(),
            deletionGeneration: UUID().uuidString, account: baseline.account
        )
        storage.saveKnownCloudFiles(revision: deleted.revision, digests: [])
        if let previousFiles, !previousFiles.isEmpty {
            Task { await cloud.deleteFiles(previousFiles) }
        }
        try await cloud.checkAccount(baseline.account)
        try await apply(nil)
        setLocalModified(deleted.modified)
        saveBaseline(account: baseline.account, remote: deleted, version: version)
        status = nil
    }

    private func prepareLogin(account: String, cloud: AccountSyncCloud) async throws {
        progressText = "iCloudの同期データを確認しています"
        let remote = try await checkSignInConnection { try await cloud.latest() }
        let version = localVersion
        progressText = "この端末のデータをまとめています"
        let local = try await prepareLocal()
        guard version == localVersion else { throw AccountSyncError.localChanged }
        try await checkSignInConnection { try await cloud.checkAccount(account) }
        guard version == localVersion else { throw AccountSyncError.localChanged }

        guard let remote else {
            let uploaded = local.snapshot.isPristine
            ? nil
            : try await push(local, version: version, replacing: nil, cloud: cloud, account: account)
            finishLogin(account: account, remote: uploaded, version: version)
            return
        }
        let matches = remote.matches(local.digest)
        if matches || (remote.isDeleted && local.snapshot.isPristine) {
            if matches {
                storage.saveKnownCloudFiles(revision: remote.revision, digests: Set(local.fileDigests.values))
            }
            setLocalModified(remote.modified)
            finishLogin(account: account, remote: remote, version: version)
        } else {
            pendingLogin = (account, remote.revision, version)
            pendingConflict = AccountSyncConflict(
                cloudName: remote.deviceName, cloudDate: remote.modified,
                usesCloud: (local.snapshot.isPristine && localModified == nil) || date(for: local.snapshot) <= remote.modified
            )
        }
    }

    private func finishLogin(account: String, remote: AccountSyncCloud.Record?, version: String) {
        saveBaseline(account: account, remote: remote, version: version)
        isLoggedIn = true
        needsReconnect = false
        status = nil
        markSynced(persists: true)
        startPolling()
    }

    private func saveBaseline(account: String, remote: AccountSyncCloud.Record?, version: String) {
        let value = Baseline(
            account: account, revision: remote?.revision,
            deletionGeneration: remote?.deletionGeneration, localVersion: version
        )
        baseline = value
        defaults.set(try? JSONEncoder().encode(value), forKey: "\(key)baseline.v2")
    }

    private func markSynced(persists: Bool) {
        let now = Date()
        lastSyncedAt = now
        if persists {
            defaults.set(now, forKey: "\(key)lastSyncedAt")
        }
    }

    private func clearSession() {
        session = UUID()
        scheduledSync?.cancel()
        polling?.cancel()
        polling = nil
        if let backgroundSync { finishBackgroundSync(backgroundSync.token, cancel: true) }
        baseline = nil
        defaults.removeObject(forKey: "\(key)baseline.v2")
        storage.clearKnownCloudFiles()
        isLoggedIn = false
    }

    private func startPolling() {
        guard isActive, isLoggedIn else { return }
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runSync()
                do { try await Task.sleep(for: .seconds(20)) }
                catch { return }
            }
        }
    }

    // 同期を別の処理として走らせる。アプリが裏に回って次の確認（20秒ごと）を止めても、
    // 送っている途中・受け取っている途中の同期は止めずに最後まで続ける
    private func runSync() async {
        let work: Task<Void, Never> = Task { [weak self] in
            guard let self else { return }
            await self.synchronize()
        }
        await work.value
    }

    private func scheduleSync() {
        guard isLoggedIn, isActive else { return }
        scheduledSync?.cancel()
        scheduledSync = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            self?.scheduledSync = nil
            await self?.runSync()
        }
    }

    private func flushBeforeSuspension() {
        guard let baseline, isLoggedIn, baseline.localVersion != localVersion, backgroundSync == nil else { return }
        scheduledSync?.cancel()
        let token = UUID()
        let id = UIApplication.shared.beginBackgroundTask(withName: "Account sync") { [weak self] in
            self?.finishBackgroundSync(token, cancel: true)
        }
        guard id != .invalid else { return }
        let work = Task { [weak self] in
            guard let self else { return }
            defer { finishBackgroundSync(token, cancel: false) }
            while isWorking {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            await synchronize(flushing: true)
        }
        backgroundSync = (token, id, work)
    }

    private func finishBackgroundSync(_ token: UUID, cancel: Bool) {
        guard let backgroundSync, token == backgroundSync.token else { return }
        self.backgroundSync = nil
        if cancel { backgroundSync.work.cancel() }
        UIApplication.shared.endBackgroundTask(backgroundSync.id)
    }

    private func synchronize(flushing: Bool = false) async {
        guard let baseline, makeSnapshot != nil, isLoggedIn, isActive || flushing,
              !isWorking, !isBusy, let cloud else { return }
        isWorking = true
        // 途中でアプリを閉じても、iOS が許すあいだ（30秒ほど）は続ける
        let backgroundTime = AccountSyncBackgroundTime(name: "GiriStair iCloud sync")
        defer {
            isWorking = false
            backgroundTime.end()
        }
        let currentSession = session
        do {
            try await cloud.checkAccount(baseline.account)
            let remote = try await cloud.latest()
            try checkSession(currentSession)
            let remoteChanged = baseline.revision != remote?.revision
            let version = localVersion
            let localChanged = baseline.localVersion != version
            let deletionChanged = baseline.deletionGeneration != remote?.deletionGeneration
            var exchanged = false

            if let remote, remoteChanged && (deletionChanged || !localChanged) {
                try await pull(remote, cloud: cloud, account: baseline.account, localVersion: version, session: currentSession)
                guard currentSession == session else { return }
                saveBaseline(account: baseline.account, remote: remote, version: version)
                exchanged = true
            } else if localChanged {
                let local = try await prepareLocal()
                try checkSession(currentSession)
                guard version == localVersion else { throw AccountSyncError.localChanged }
                if let remote, remote.matches(local.digest) {
                    storage.saveKnownCloudFiles(revision: remote.revision, digests: Set(local.fileDigests.values))
                    saveBaseline(account: baseline.account, remote: remote, version: version)
                } else if let remote, remoteChanged, date(for: local.snapshot) <= remote.modified {
                    try await pull(
                        remote, cloud: cloud, account: baseline.account, localVersion: version,
                        session: currentSession, local: local
                    )
                    guard currentSession == session else { return }
                    saveBaseline(account: baseline.account, remote: remote, version: version)
                    exchanged = true
                } else if remote != nil || !remoteChanged {
                    let updated = try await push(
                        local, version: version, replacing: remote, cloud: cloud,
                        account: baseline.account, session: currentSession
                    )
                    saveBaseline(account: baseline.account, remote: updated, version: version)
                    exchanged = true
                } else {
                    // A previously synced record disappeared outside the app. Require explicit login.
                    throw AccountSyncError.cloudRecordRemoved
                }
            } else if remoteChanged {
                throw AccountSyncError.cloudRecordRemoved
            }
            status = nil
            markSynced(persists: exchanged)
        } catch AccountSyncError.accountChanged {
            guard currentSession == session else { return }
            clearSession()
            status = AccountSyncError.accountChanged.localizedDescription
        } catch AccountSyncError.cloudRecordRemoved {
            guard currentSession == session else { return }
            clearSession()
            status = AccountSyncError.cloudRecordRemoved.localizedDescription
        } catch AccountSyncError.localChanged {
            scheduleSync()
        } catch AccountSyncError.cloudChanged {
            scheduleSync()
        } catch is CancellationError {
            return
        } catch {
            if currentSession == session { status = AccountSyncError.message(for: error) }
        }
    }

    private func checkSession(_ expected: UUID?) throws {
        try Task.checkCancellation()
        if let expected, expected != session { throw CancellationError() }
    }

    // この端末の内容をまとめ、ファイルの中身のハッシュを計算する（前に計算したファイルは、大きさと更新日時が同じなら使い回す）
    private func prepareLocal() async throws -> PreparedLocal {
        guard let makeSnapshot else { throw AccountSyncError.notReady }
        let snapshot = try await makeSnapshot()
        let files = snapshot.files
        let core = snapshot.data
        let cache = storage.digestCache
        let result = await Task.detached(priority: .utility) {
            () -> (digests: [String: String], sizes: [String: Int64], cache: [String: AccountSyncCachedDigest], coreDigest: String) in
            var newCache: [String: AccountSyncCachedDigest] = [:]
            var digests: [String: String] = [:]
            var sizes: [String: Int64] = [:]
            for file in files {
                let path = file.url.path
                guard let values = try? file.url.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
                ),
                      values.isRegularFile == true,
                      let size = values.fileSize
                else {
                    continue
                }
                let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                let digest: String
                if let cached = cache[path], cached.size == Int64(size), cached.modified == modified {
                    digest = cached.digest
                } else {
                    guard let data = try? Data(contentsOf: file.url, options: .mappedIfSafe) else { continue }
                    digest = AccountSyncCloud.hexHash(data)
                }
                newCache[path] = AccountSyncCachedDigest(size: Int64(size), modified: modified, digest: digest)
                digests[file.name] = digest
                sizes[file.name] = Int64(size)
            }
            return (digests, sizes, newCache, AccountSyncCloud.hexHash(core))
        }.value
        storage.updateDigestCache(result.cache)
        let manifestFiles = files.compactMap { file in
            result.digests[file.name].map {
                AccountSyncCloud.ManifestFile(name: file.name, digest: $0, size: result.sizes[file.name] ?? 0)
            }
        }
        return PreparedLocal(
            snapshot: snapshot,
            fileDigests: result.digests,
            fileSizes: result.sizes,
            digest: AccountSyncCloud.overallDigest(coreDigest: result.coreDigest, files: manifestFiles)
        )
    }

    private func pull(
        _ record: AccountSyncCloud.Record, cloud: AccountSyncCloud, account: String,
        localVersion expectedVersion: String, session: UUID? = nil, local: PreparedLocal? = nil
    ) async throws {
        if record.isDeleted {
            try await cloud.checkAccount(account)
            try checkSession(session)
            guard expectedVersion == localVersion else { throw AccountSyncError.localChanged }
            try await apply(nil)
            storage.saveKnownCloudFiles(revision: record.revision, digests: [])
            if expectedVersion == localVersion { setLocalModified(record.modified) }
            return
        }
        if isBusy { progressText = "iCloudから受け取っています" }
        let manifest = try await cloud.manifest(for: record)
        let prepared: PreparedLocal
        if let local {
            prepared = local
        } else {
            prepared = try await prepareLocal()
        }
        try checkSession(session)
        // この端末と中身が違うファイルだけを受け取る
        let needed = manifest.files.filter { prepared.fileDigests[$0.name] != $0.digest }
        let staging = storage.makeStagingDirectory()
        defer { storage.removeDirectory(staging) }
        let downloaded = try await cloud.downloadFiles(Set(needed.map(\.digest)), into: staging) { [weak self] done, total in
            guard let self, self.isBusy else { return }
            self.progressText = "写真などを受け取っています（\(done)/\(total)）"
        }
        var changed: [String: URL] = [:]
        for file in needed {
            if let url = downloaded[file.digest] {
                changed[file.name] = url
            }
        }
        try await cloud.checkAccount(account)
        try checkSession(session)
        guard expectedVersion == localVersion else { throw AccountSyncError.localChanged }
        try await apply(
            AccountSyncReceivedSnapshot(
                data: manifest.core,
                changedFiles: changed,
                fileNames: Set(manifest.files.map(\.name))
            )
        )
        storage.saveKnownCloudFiles(revision: record.revision, digests: Set(manifest.files.map(\.digest)))
        if expectedVersion == localVersion { setLocalModified(record.modified) }
    }

    private func apply(_ received: AccountSyncReceivedSnapshot?) async throws {
        guard let applySnapshot else { throw AccountSyncError.notReady }
        isApplying = true
        defer { isApplying = false }
        try await applySnapshot(received)
    }

    private func push(
        _ local: PreparedLocal, version: String, replacing remote: AccountSyncCloud.Record?,
        cloud: AccountSyncCloud, account: String, session: UUID? = nil
    ) async throws -> AccountSyncCloud.Record {
        try checkSession(session)
        guard version == localVersion else { throw AccountSyncError.localChanged }
        let localDigests = Set(local.fileDigests.values)
        // 前に同期したときの iCloud の内容が今も同じなら、そこにあるファイルは確かめずに使う
        let previousFiles = storage.knownCloudFiles(for: remote?.revision)
        let candidates = localDigests.subtracting(previousFiles ?? [])
        var missing = Set<String>()
        if !candidates.isEmpty {
            if isBusy { progressText = "iCloudにある写真などを確かめています" }
            let existing = try await cloud.existingFiles(candidates)
            missing = candidates.subtracting(existing)
            try checkSession(session)
        }
        if !missing.isEmpty {
            var urls: [String: URL] = [:]
            for file in local.snapshot.files {
                if let digest = local.fileDigests[file.name], missing.contains(digest), urls[digest] == nil {
                    urls[digest] = file.url
                }
            }
            try await cloud.uploadFiles(urls) { [weak self] done, total in
                guard let self, self.isBusy else { return }
                self.progressText = "写真などを送っています（\(done)/\(total)）"
            }
            try checkSession(session)
        }
        guard version == localVersion else { throw AccountSyncError.localChanged }
        if isBusy {
            let size = ByteCountFormatter.string(fromByteCount: Int64(local.snapshot.data.count), countStyle: .file)
            progressText = "データを送っています（\(size)）"
        }
        let saved = try await cloud.saveManifest(
            core: local.snapshot.data, files: local.manifestFiles, replacing: remote,
            modified: localModified ?? local.snapshot.lastModified ?? Date(),
            deviceName: local.snapshot.deviceName,
            deletionGeneration: remote?.deletionGeneration ?? "initial", account: account
        )
        // 前の内容だけにあったファイルを消す（前の内容が分かるときだけ。消せなくても同期には困らない）
        if let previousFiles {
            let removed = previousFiles.subtracting(localDigests)
            if !removed.isEmpty {
                Task { await cloud.deleteFiles(removed) }
            }
        }
        storage.saveKnownCloudFiles(revision: saved.revision, digests: localDigests)
        // Once the server has accepted a save, keep its baseline even if a newer edit
        // cancelled the debounce task while the write was in flight.
        if let session, session != self.session { throw CancellationError() }
        return saved
    }

    private func date(for local: AccountSyncLocalSnapshot) -> Date {
        localModified ?? local.lastModified ?? Date(timeIntervalSince1970: 0)
    }

    private func setLocalModified(_ date: Date) {
        localModified = date
        defaults.set(date, forKey: "\(key)localModified")
    }
}

@MainActor
private final class AccountSyncConnectionCheck<Value> {
    private var continuation: CheckedContinuation<Value, Error>?
    var request: Task<Void, Never>?
    var deadline: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<Value, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        request?.cancel()
        deadline?.cancel()
        request = nil
        deadline = nil
        continuation.resume(with: result)
    }
}

private enum AccountSyncError: LocalizedError {
    case noAccount, accountRestricted, accountUnavailable, accountChanged, connectionTimedOut
    case notReady, localChanged, cloudChanged, invalidData, cloudRecordRemoved

    var errorDescription: String? {
        switch self {
        case .noAccount: "端末の「設定」でApple Accountにサインインしてからお試しください。"
        case .accountRestricted: "この端末ではiCloudの利用が制限されています。端末の「設定」を確認してください。"
        case .accountUnavailable: "iCloudに接続できません。通信やiCloudの設定を確認してからお試しください。"
        case .accountChanged: "端末のApple Accountが変更されました。同期するにはもう一度ログインしてください。"
        case .connectionTimedOut: "iCloudへの接続が時間内に完了しませんでした。通信と端末のiCloud設定を確認してから、再試行してください。"
        case .notReady: "同期の準備ができていません。少し待ってからお試しください。"
        case .localChanged: "比較中にこの端末のデータが更新されました。もう一度お試しください。"
        case .cloudChanged: "処理中に別の端末でデータが更新されました。もう一度お試しください。"
        case .invalidData: "iCloudのデータを確認できませんでした。少し待ってからお試しください。"
        case .cloudRecordRemoved: "iCloudの同期データが見つかりません。同期するにはもう一度ログインしてください。"
        }
    }

    static func message(for error: Error) -> String {
        guard var cloudError = error as? CKError else { return error.localizedDescription }
        // 1件だけの保存・読み込みの失敗は、その中のエラーで説明する
        if cloudError.code == .partialFailure,
           let inner = cloudError.partialErrorsByItemID?.values.first as? CKError {
            cloudError = inner
        }
        let code = "（CloudKit \(cloudError.code.rawValue)）"
        switch cloudError.code {
        case .serverRejectedRequest, .invalidArguments:
            // TestFlight・App Store は Production を使うため、スキーマを反映していないと保存できない
            return "iCloudに保存できませんでした。CloudKit Console で AccountSnapshot のスキーマが Production に反映されているか確認してください。" +
            code + "\n" + cloudError.localizedDescription
        case .limitExceeded, .assetFileNotFound, .assetFileModified, .assetNotAvailable:
            return "同期するデータが大きすぎるか、送る途中で変わったため、iCloudに保存できませんでした。" + code
        case .zoneBusy, .serverResponseLost:
            return "iCloudが混み合っています。時間をおいて再試行してください。" + code
        case .missingEntitlement, .badContainer, .badDatabase:
            return "このビルドでiCloudの同期領域に接続できません。アプリの署名とiCloudコンテナの設定を確認してください。"
        case .notAuthenticated, .permissionFailure:
            return "iCloudにアクセスできません。端末の「設定」でApple Accountと、このアプリのiCloud利用設定を確認してください。"
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited:
            return "iCloudと通信できませんでした。通信環境を確認し、時間をおいて再試行してください。"
        case .quotaExceeded:
            return "iCloudの空き容量が不足しています。空き容量を確認してから再試行してください。"
        default:
            return cloudError.localizedDescription + code
        }
    }
}

// MARK: - 端末に残す同期の記録

// ファイルの中身のハッシュ（大きさと更新日時が同じなら、計算し直さない）
private struct AccountSyncCachedDigest: Codable {
    let size: Int64
    let modified: Double
    let digest: String
}

// 同期の記録（Application Support/AccountSync）。UserDefaults には大きな一覧を入れない
@MainActor
private final class AccountSyncStorage {
    private struct KnownCloudFiles: Codable {
        let revision: String
        let digests: [String]
    }

    private let directory: URL?
    private let digestCacheURL: URL?
    private let knownFilesURL: URL?
    private let writeQueue = DispatchQueue(label: "GiriStair.accountSync.storage", qos: .utility)
    // 起動を遅くしないよう、同期で初めて使うときに読み込む
    private var loadedDigestCache: [String: AccountSyncCachedDigest]?
    private var loadedKnownFiles: KnownCloudFiles??

    init(app: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AccountSync", isDirectory: true)
        directory = base
        digestCacheURL = base?.appendingPathComponent("\(app)-file-digests.json")
        knownFilesURL = base?.appendingPathComponent("\(app)-cloud-files.json")
    }

    var digestCache: [String: AccountSyncCachedDigest] {
        if let loadedDigestCache { return loadedDigestCache }
        let loaded = digestCacheURL
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: AccountSyncCachedDigest].self, from: $0) } ?? [:]
        loadedDigestCache = loaded
        return loaded
    }

    private var knownFiles: KnownCloudFiles? {
        if let loadedKnownFiles { return loadedKnownFiles }
        let loaded = knownFilesURL
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(KnownCloudFiles.self, from: $0) }
        loadedKnownFiles = .some(loaded)
        return loaded
    }

    func updateDigestCache(_ cache: [String: AccountSyncCachedDigest]) {
        let current = digestCache
        let changed = cache.count != current.count || cache.contains {
            current[$0.key]?.digest != $0.value.digest || current[$0.key]?.modified != $0.value.modified
        }
        loadedDigestCache = cache
        if changed { write(cache, to: digestCacheURL) }
    }

    // 指定した iCloud の内容（revision）にあると分かっているファイル（分からないときは nil）
    func knownCloudFiles(for revision: String?) -> Set<String>? {
        guard let revision, let knownFiles, knownFiles.revision == revision else { return nil }
        return Set(knownFiles.digests)
    }

    func saveKnownCloudFiles(revision: String, digests: Set<String>) {
        let value = KnownCloudFiles(revision: revision, digests: digests.sorted())
        loadedKnownFiles = .some(value)
        write(value, to: knownFilesURL)
    }

    func clearKnownCloudFiles() {
        loadedKnownFiles = .some(nil)
        if let knownFilesURL {
            writeQueue.async { try? FileManager.default.removeItem(at: knownFilesURL) }
        }
    }

    // 受け取ったファイルを置く一時フォルダ
    func makeStagingDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AccountSync-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func removeDirectory(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func write<Value: Encodable>(_ value: Value, to url: URL?) {
        guard let url, let data = try? JSONEncoder().encode(value) else { return }
        let directory = directory
        writeQueue.async {
            if let directory {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            try? data.write(to: url, options: [.atomic])
        }
    }
}

// CloudKit の処理の、レコードごとの結果を集める（結果は CloudKit の別のスレッドから届く）
private final class AccountSyncRecordResults: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [CKRecord.ID: Result<CKRecord, Error>] = [:]

    func set(_ result: Result<CKRecord, Error>, for recordID: CKRecord.ID) {
        lock.lock()
        results[recordID] = result
        lock.unlock()
    }

    // 全体の結果。一部だけ失敗したとき（partialFailure）は、レコードごとの結果で判断する
    func finish(
        _ result: Result<Void, Error>,
        continuation: CheckedContinuation<[CKRecord.ID: Result<CKRecord, Error>], Error>
    ) {
        lock.lock()
        let collected = results
        lock.unlock()
        switch result {
        case .success:
            continuation.resume(returning: collected)
        case .failure(let error):
            if let cloudError = error as? CKError, cloudError.code == .partialFailure, !collected.isEmpty {
                continuation.resume(returning: collected)
            } else {
                continuation.resume(throwing: error)
            }
        }
    }
}

// アプリが裏に回っても、iOS が許すあいだ（30秒ほど）処理を続けるための印
@MainActor
private final class AccountSyncBackgroundTime {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // 時間切れ：iOS に返す（続きは、次にアプリを開いたときの同期で行う）
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

// MARK: - CloudKit

// 同期の内容（manifest）1件と、ファイル（中身のハッシュごと）を、どちらも AccountSnapshot のレコードとして保存する
// （CloudKit のスキーマに新しいレコードの種類・項目を足さずに使えるように）。
// 前の仕組み（account-snapshot-v1 に全部をまとめた1ファイル）とはレコードの名前が違うので、前のビルドとは混ざらない。
@MainActor
private final class AccountSyncCloud {
    struct Record {
        let record: CKRecord
        let revision: String
        let deletionGeneration: String
        let modified: Date
        let deviceName: String
        let digest: String
        let isDeleted: Bool

        init(_ record: CKRecord) throws {
            guard let revision = record["revision"] as? String,
                  let deletionGeneration = record["deletionGeneration"] as? String,
                  let modified = record["updatedAt"] as? Date,
                  let deviceName = record["deviceName"] as? String,
                  let digest = record["digest"] as? String,
                  let deleted = record["deleted"] as? NSNumber else {
                throw AccountSyncError.invalidData
            }
            self.record = record
            self.revision = revision
            self.deletionGeneration = deletionGeneration
            self.modified = modified
            self.deviceName = deviceName
            self.digest = digest
            isDeleted = deleted.boolValue
        }

        func matches(_ localDigest: String) -> Bool {
            !isDeleted && digest == localDigest
        }
    }

    struct ManifestFile: Codable, Hashable {
        let name: String
        let digest: String
        let size: Int64

        enum CodingKeys: String, CodingKey {
            case name = "n"
            case digest = "d"
            case size = "s"
        }
    }

    struct Manifest {
        let core: Data
        let files: [ManifestFile]
    }

    private let container: CKContainer
    private let manifestID = CKRecord.ID(recordName: "account-manifest-v2")
    private let recordType = "AccountSnapshot"
    private let fields = ["revision", "deletionGeneration", "updatedAt", "deviceName", "digest", "deleted"]
    // 端末の Apple Account（変わったときは CKAccountChanged で読み直す）
    private var cachedAccount: String?
    private var accountObserver: NSObjectProtocol?

    init(containerIdentifier: String) {
        container = CKContainer(identifier: containerIdentifier)
        accountObserver = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.cachedAccount = nil
            }
        }
    }

    private func fileID(_ digest: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "account-file-\(digest)")
    }

    func accountIdentifier() async throws -> String {
        switch try await container.accountStatus() {
        case .available:
            if let cachedAccount { return cachedAccount }
            let id = try await container.userRecordID()
            let value = Self.hash(Data(id.recordName.utf8))
            cachedAccount = value
            return value
        case .noAccount:
            cachedAccount = nil
            throw AccountSyncError.noAccount
        case .restricted:
            cachedAccount = nil
            throw AccountSyncError.accountRestricted
        default:
            throw AccountSyncError.accountUnavailable
        }
    }

    func checkAccount(_ expected: String) async throws {
        do {
            let identifier = try await accountIdentifier()
            guard identifier == expected else { throw AccountSyncError.accountChanged }
        } catch AccountSyncError.noAccount, AccountSyncError.accountRestricted {
            throw AccountSyncError.accountChanged
        }
    }

    // 同期の内容の記録（中身のファイルは読まない）
    func latest() async throws -> Record? {
        do {
            let records = try await container.privateCloudDatabase.records(for: [manifestID], desiredKeys: fields)
            guard let result = records[manifestID] else { throw AccountSyncError.invalidData }
            return try Record(result.get())
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }

    // 同期の内容（文字のデータとファイルの一覧）
    func manifest(for record: Record) async throws -> Manifest {
        let received = try await container.privateCloudDatabase.record(for: manifestID)
        guard try Record(received).revision == record.revision else { throw AccountSyncError.cloudChanged }
        guard let url = (received["payload"] as? CKAsset)?.fileURL else {
            throw AccountSyncError.invalidData
        }
        let expectedDigest = record.digest
        return try await Task.detached(priority: .utility) { () -> Manifest in
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let manifest = try AccountSyncCloud.decodeManifest(data)
            let digest = AccountSyncCloud.overallDigest(
                coreDigest: AccountSyncCloud.hexHash(manifest.core),
                files: manifest.files
            )
            guard digest == expectedDigest else { throw AccountSyncError.invalidData }
            return manifest
        }.value
    }

    func saveManifest(
        core: Data?, files: [ManifestFile], replacing previous: Record?, modified: Date,
        deviceName: String, deletionGeneration: String, account: String
    ) async throws -> Record {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let coreData = core ?? Data()
        let digest = try await Task.detached(priority: .utility) { () -> String in
            let payload = try AccountSyncCloud.encodeManifest(core: coreData, files: files)
            try payload.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return AccountSyncCloud.overallDigest(coreDigest: AccountSyncCloud.hexHash(coreData), files: files)
        }.value
        try await checkAccount(account)
        try Task.checkCancellation()
        let record = previous?.record ?? CKRecord(recordType: recordType, recordID: manifestID)
        record["payload"] = CKAsset(fileURL: file)
        record["revision"] = UUID().uuidString as NSString
        record["deletionGeneration"] = deletionGeneration as NSString
        record["updatedAt"] = modified as NSDate
        record["deviceName"] = deviceName as NSString
        record["digest"] = digest as NSString
        record["deleted"] = NSNumber(value: core == nil ? 1 : 0)
        do {
            let results = try await container.privateCloudDatabase.modifyRecords(
                saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
            )
            guard let result = results.saveResults[manifestID] else { throw AccountSyncError.invalidData }
            return try Record(result.get())
        } catch let error as CKError where error.code == .serverRecordChanged {
            throw AccountSyncError.cloudChanged
        }
    }

    // iCloud にもうあるファイル（中身のハッシュ）
    func existingFiles(_ digests: Set<String>) async throws -> Set<String> {
        let all = digests.sorted()
        var existing = Set<String>()
        for start in stride(from: 0, to: all.count, by: 200) {
            try Task.checkCancellation()
            let part = Array(all[start..<min(start + 200, all.count)])
            let results = try await container.privateCloudDatabase.records(for: part.map { fileID($0) }, desiredKeys: [])
            for digest in part {
                guard let result = results[fileID(digest)] else { continue }
                switch result {
                case .success:
                    existing.insert(digest)
                case .failure(let error):
                    if let cloudError = error as? CKError, cloudError.code == .unknownItem { continue }
                    throw error
                }
            }
        }
        return existing
    }

    // ファイルを送る（中身のハッシュ → 端末のファイル）。何回かに分けて送る
    func uploadFiles(_ files: [String: URL], progress: @MainActor (Int, Int) -> Void) async throws {
        let entries = files.sorted { $0.key < $1.key }
        var index = 0
        progress(0, entries.count)
        while index < entries.count {
            var batch: [CKRecord] = []
            var bytes = 0
            while index < entries.count && batch.count < 20 {
                let (digest, url) = entries[index]
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                if !batch.isEmpty && bytes + size > 25_000_000 { break }
                let record = CKRecord(recordType: recordType, recordID: fileID(digest))
                record["payload"] = CKAsset(fileURL: url)
                record["digest"] = digest as NSString
                batch.append(record)
                bytes += size
                index += 1
            }
            try Task.checkCancellation()
            let results = try await Self.saveLongLived(batch, in: container.privateCloudDatabase)
            for record in batch {
                guard let result = results[record.recordID] else { throw AccountSyncError.invalidData }
                _ = try result.get()
            }
            progress(index, entries.count)
        }
    }

    // ファイルを受け取って一時フォルダに置く（中身のハッシュ → 一時ファイル）。
    // iCloud に見つからない・中身が違うファイルは入れない（この端末のファイルをそのまま使う）
    func downloadFiles(
        _ digests: Set<String>, into directory: URL, progress: @MainActor (Int, Int) -> Void
    ) async throws -> [String: URL] {
        let all = digests.sorted()
        var result: [String: URL] = [:]
        progress(0, all.count)
        for start in stride(from: 0, to: all.count, by: 10) {
            try Task.checkCancellation()
            let part = Array(all[start..<min(start + 10, all.count)])
            let results = try await Self.fetchLongLived(
                part.map { fileID($0) }, desiredKeys: ["payload", "digest"], in: container.privateCloudDatabase
            )
            var assets: [(digest: String, url: URL)] = []
            for digest in part {
                guard let fetched = results[fileID(digest)] else { continue }
                switch fetched {
                case .success(let record):
                    if let url = (record["payload"] as? CKAsset)?.fileURL {
                        assets.append((digest, url))
                    }
                case .failure(let error):
                    if let cloudError = error as? CKError, cloudError.code == .unknownItem { continue }
                    throw error
                }
            }
            let fetchedAssets = assets
            let copied = await Task.detached(priority: .utility) { () -> [String: URL] in
                var copied: [String: URL] = [:]
                for asset in fetchedAssets {
                    let target = directory.appendingPathComponent(asset.digest)
                    try? FileManager.default.removeItem(at: target)
                    do {
                        try FileManager.default.copyItem(at: asset.url, to: target)
                        let data = try Data(contentsOf: target, options: .mappedIfSafe)
                        if AccountSyncCloud.hexHash(data) == asset.digest {
                            copied[asset.digest] = target
                        } else {
                            try? FileManager.default.removeItem(at: target)
                        }
                    } catch {
                        continue
                    }
                }
                return copied
            }.value
            result.merge(copied) { first, _ in first }
            progress(start + part.count, all.count)
        }
        return result
    }

    // 使わなくなったファイルを消す（消せなくても同期には困らないので、失敗は気にしない）
    func deleteFiles(_ digests: Set<String>) async {
        let all = digests.sorted()
        for start in stride(from: 0, to: all.count, by: 200) {
            let part = all[start..<min(start + 200, all.count)].map { fileID($0) }
            _ = try? await container.privateCloudDatabase.modifyRecords(
                saving: [], deleting: part, savePolicy: .allKeys, atomically: false
            )
        }
    }

    // 写真などを送る・受け取る処理は「長く続く処理」（long-lived）にする。
    // アプリが裏に回って止まっているあいだも iOS が続け、アプリに戻ったときに結果を受け取る
    // （アプリが終了していたときは、次の同期で、まだ送れていない分から続ける）
    nonisolated private static func longLivedConfiguration() -> CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.isLongLived = true
        configuration.qualityOfService = .utility
        return configuration
    }

    nonisolated private static func saveLongLived(
        _ records: [CKRecord], in database: CKDatabase
    ) async throws -> [CKRecord.ID: Result<CKRecord, Error>] {
        let collector = AccountSyncRecordResults()
        return try await withCheckedThrowingContinuation { continuation in
            let operation = CKModifyRecordsOperation(recordsToSave: records, recordIDsToDelete: nil)
            operation.savePolicy = .allKeys
            operation.isAtomic = false
            operation.configuration = longLivedConfiguration()
            operation.perRecordSaveBlock = { recordID, result in
                collector.set(result, for: recordID)
            }
            operation.modifyRecordsResultBlock = { result in
                collector.finish(result, continuation: continuation)
            }
            database.add(operation)
        }
    }

    nonisolated private static func fetchLongLived(
        _ recordIDs: [CKRecord.ID], desiredKeys: [CKRecord.FieldKey], in database: CKDatabase
    ) async throws -> [CKRecord.ID: Result<CKRecord, Error>] {
        let collector = AccountSyncRecordResults()
        return try await withCheckedThrowingContinuation { continuation in
            let operation = CKFetchRecordsOperation(recordIDs: recordIDs)
            operation.desiredKeys = desiredKeys
            operation.configuration = longLivedConfiguration()
            operation.perRecordResultBlock = { recordID, result in
                collector.set(result, for: recordID)
            }
            operation.fetchRecordsResultBlock = { result in
                collector.finish(result, continuation: continuation)
            }
            database.add(operation)
        }
    }

    // 同期の内容の形：「LSY2」・ファイルの一覧（JSON）の長さ（4バイト）・ファイルの一覧・文字のデータ
    private nonisolated static let manifestMagic = Data("LSY2".utf8)

    nonisolated static func encodeManifest(core: Data, files: [ManifestFile]) throws -> Data {
        let list = try JSONEncoder().encode(files)
        var data = manifestMagic
        let length = UInt32(list.count)
        data.append(contentsOf: [
            UInt8((length >> 24) & 0xFF), UInt8((length >> 16) & 0xFF),
            UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)
        ])
        data.append(list)
        data.append(core)
        return data
    }

    nonisolated static func decodeManifest(_ data: Data) throws -> Manifest {
        let bytes = [UInt8](data.prefix(8))
        guard bytes.count == 8, Data(bytes.prefix(4)) == manifestMagic else { throw AccountSyncError.invalidData }
        let length = bytes[4..<8].reduce(0) { ($0 << 8) | Int($1) }
        let listStart = data.startIndex + 8
        guard data.count - 8 >= length else { throw AccountSyncError.invalidData }
        let files = try JSONDecoder().decode([ManifestFile].self, from: data.subdata(in: listStart..<(listStart + length)))
        let core = data.subdata(in: (listStart + length)..<data.endIndex)
        return Manifest(core: core, files: files)
    }

    // 文字のデータとファイルの一覧をまとめたハッシュ（名前の順に並べて計算する）
    nonisolated static func overallDigest(coreDigest: String, files: [ManifestFile]) -> String {
        var text = "core\t\(coreDigest)\n"
        for file in files.sorted(by: { $0.name < $1.name }) {
            text += "\(file.name)\t\(file.digest)\n"
        }
        return hexHash(Data(text.utf8))
    }

    nonisolated static func hexHash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func hash(_ data: Data) -> String {
        Data(SHA256.hash(data: data)).base64EncodedString()
    }
}
