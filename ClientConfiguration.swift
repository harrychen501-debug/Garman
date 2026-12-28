// MARK: - Sources/GarminBar/Developer/DeveloperConfiguration.swift

import Foundation

struct DeveloperConfiguration: Codable, Equatable {
    // Missing or null in older preferences must keep authentication enabled.
    var requireAPIKey: Bool? = true
    var requiresAPIKey: Bool { requireAPIKey != false }
    var primaryKeyEnabled: Bool? = true
    var enabled = false
    var host = "127.0.0.1"
    var port = 17890
    var https = false
    var publicHost = "localhost"
    var webhookEnabled = false
    var webhookURL = ""
    var webhookInterval = 60
    var webhookMetrics: Set<String> = []
    func clientExample(baseURL: String) -> String {
        var server = ["type": "http", "url": baseURL + "/mcp"] as [String: Any]
        if requiresAPIKey { server["headers"] = ["Authorization": "Bearer <WRISTBEAM_API_KEY>"] }
        guard let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["wristbeam": server]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Sources/GarminBar/Developer/DeveloperClients.swift

import Foundation

enum DeveloperScope: String, CaseIterable, Codable, Identifiable {
    case status, metrics, history, activities, summary
    var id: String { rawValue }
    var title: String {
        switch self {
        case .status: return "连接与同步状态"
        case .metrics: return "当前健康指标"
        case .history: return "历史曲线与 HRV"
        case .activities: return "运动记录"
        case .summary: return "健康摘要"
        }
    }
}

struct DeveloperClientCredential: Codable, Identifiable {
    var id = UUID()
    var name: String
    var key: String
    var scopes: Set<DeveloperScope>
    var createdAt = Date()
    var lastUsedAt: Date?
    var revokedAt: Date?
    var enabled: Bool { revokedAt == nil }
}

final class DeveloperClientStore {
    let url: URL
    private let lock = NSRecursiveLock()
    init(url: URL) { self.url = url }
    func update(_ change: (inout [DeveloperClientCredential]) throws -> Void) throws -> [DeveloperClientCredential] {
        lock.lock(); defer { lock.unlock() }
        var clients = try load()
        try change(&clients)
        try save(clients)
        return clients
    }
    private struct Envelope: Codable { var schemaVersion = 1; var clients: [DeveloperClientCredential] }
    func load() throws -> [DeveloperClientCredential] {
        lock.lock(); defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        guard data.count <= 128 * 1024 else { throw DeveloperError.invalid("Invalid client credentials") }
        let value = try JSONDecoder().decode(Envelope.self, from: data)
        guard value.schemaVersion == 1, value.clients.count <= 32,
              Set(value.clients.map(\.id)).count == value.clients.count else { throw DeveloperError.invalid("Invalid client credentials") }
        for client in value.clients where client.enabled { _ = try DeveloperSecrets.validated(client.key) }
        return value.clients
    }
    func save(_ clients: [DeveloperClientCredential]) throws {
        lock.lock(); defer { lock.unlock() }
        guard clients.count <= 32 else { throw DeveloperError.invalid("最多保存 32 个客户端，请移除已撤销的项目") }
        try GarminPrivateFile.write(JSONEncoder().encode(Envelope(clients: clients)), to: url)
    }
    static func create(name: String, scopes: Set<DeveloperScope>) throws -> DeveloperClientCredential {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 80, !scopes.isEmpty else { throw DeveloperError.invalid("请填写客户端名称并选择权限") }
        return DeveloperClientCredential(name: title, key: try DeveloperSecrets.generate(), scopes: scopes)
    }
}

// MARK: - Sources/GarminBar/Developer/DeveloperClientManagement.swift

import AppKit

@MainActor extension DeveloperAccess {
    func createClient(name: String, scopes: Set<DeveloperScope>) {
        changeClients { values in values.append(try DeveloperClientStore.create(name: name, scopes: scopes)) }
    }
    func revokeClient(_ id: UUID) {
        changeClients { values in
            guard let index = values.firstIndex(where: { $0.id == id }) else { return }
            values[index].revokedAt = Date(); values[index].key = ""
        }
    }
    func removeRevokedClient(_ id: UUID) {
        changeClients { values in values.removeAll { $0.id == id && !$0.enabled } }
    }
    private func changeClients(_ operation: @escaping (inout [DeveloperClientCredential]) throws -> Void) {
        guard !isManagingKey, !isApplying else { return }
        isManagingKey = true
        let store = clientStore
        Task {
            defer { isManagingKey = false }
            do {
                let values = try await Task.detached(priority: .utility) { try store.update(operation) }.value
                clients = values; accountChanged(); clientStatus = "客户端权限已保存"
            } catch { clientStatus = error.localizedDescription }
        }
    }
    func recordClientAccess(_ id: UUID) {
        guard let index = clients.firstIndex(where: { $0.id == id }),
              Date().timeIntervalSince(clients[index].lastUsedAt ?? .distantPast) >= 60 else { return }
        let date = Date(), store = clientStore
        clients[index].lastUsedAt = date
        Task {
            do {
                _ = try await Task.detached(priority: .utility) {
                    try store.update { values in
                        if let index = values.firstIndex(where: { $0.id == id && $0.enabled }) { values[index].lastUsedAt = date }
                    }
                }.value
            } catch { clientStatus = "无法保存客户端访问记录" }
        }
    }
    func copyClientKey(_ id: UUID) {
        guard let client = clients.first(where: { $0.id == id && $0.enabled }) else { return }
        NSPasteboard.general.clearContents()
        clientStatus = NSPasteboard.general.setString(client.key, forType: .string) && NSPasteboard.general.string(forType: .string) == client.key ? "密钥已复制" : "无法写入剪贴板，请重试"
    }
    func exportClientKey(_ id: UUID) {
        guard let client = clients.first(where: { $0.id == id && $0.enabled }), !isManagingKey else { return }
        isManagingKey = true
        Task {
            defer { isManagingKey = false }
            let panel = NSSavePanel(); panel.nameFieldStringValue = "wristbeam-client-key.txt"
            let response = await withCheckedContinuation { continuation in
                if let window = NSApp.keyWindow { panel.beginSheetModal(for: window) { continuation.resume(returning: $0) } }
                else { panel.begin { continuation.resume(returning: $0) } }
            }
            guard response == .OK, let url = panel.url else { return }
            do {
                try await Task.detached(priority: .utility) { try DeveloperSecrets.export(client.key, to: url) }.value
                clientStatus = "密钥已导出"
            } catch { clientStatus = error.localizedDescription }
        }
    }
}

// MARK: - Sources/GarminBar/Developer/DeveloperSecrets.swift

import Foundation
import Security
import Darwin

struct DeveloperKeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Keychain (\(status)): " + ((SecCopyErrorMessageString(status, nil) as String?) ?? "Unable to access saved key")
    }
}

/// User-managed local credentials. Keychain is read only by explicit legacy import.
final class DeveloperSecrets {
    private let directory: URL
    private let lock = NSRecursiveLock()
    init(directory: URL = AppPaths.directory("Developer").appendingPathComponent("Credentials", isDirectory: true)) {
        self.directory = directory
    }
    private func url(_ name: String) throws -> URL {
        guard ["api", "webhook", "certificatePassword"].contains(name) else { throw DeveloperError.invalid("Unknown credential") }
        return directory.appendingPathComponent(name + ".key")
    }
    static func validated(_ text: String) throws -> String {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~+/=")
        guard (32...512).contains(value.utf8.count), value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw DeveloperError.invalid("密钥需为 32–512 位字母、数字或 -._~+/=，不能包含空格")
        }
        return value
    }
    func load(_ name: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        let file = try url(name)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 4096 else { throw DeveloperError.invalid("Invalid credential file") }
            let data = try Data(contentsOf: file)
            guard let value = String(data: data, encoding: .utf8) else { throw DeveloperError.invalid("Invalid credential encoding") }
            return name == "certificatePassword" ? value : try Self.validated(value)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }
    func save(_ value: String, name: String) throws {
        lock.lock(); defer { lock.unlock() }
        let value = name == "certificatePassword" ? value : try Self.validated(value)
        guard value.utf8.count <= 4096 else { throw DeveloperError.invalid("Credential is too long") }
        try GarminPrivateFile.write(Data(value.utf8), to: url(name))
    }
    func key(_ name: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        if let value = try load(name), !value.isEmpty { return value }
        let value = try Self.generate(); try save(value, name: name)
        return value
    }
    /// Export a plain UTF-8 key without changing permissions of the user's folder.
    static func export(_ value: String, to destination: URL) throws {
        let value = try validated(value)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".wristbeam-key-" + UUID().uuidString)
        let descriptor = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: temporary) }
        try handle.write(contentsOf: Data((value + "\n").utf8)); try handle.synchronize(); try handle.close()
        guard Darwin.rename(temporary.path, destination.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    static func decoded(status: OSStatus, data: Data?) throws -> String? {
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DeveloperKeychainError(status: status) }
        guard let data, let value = String(data: data, encoding: .utf8) else { throw DeveloperKeychainError(status: errSecDecode) }
        return value
    }
    static func legacyKey(_ name: String) throws -> String {
        guard ["api", "webhook", "certificatePassword"].contains(name) else { throw DeveloperError.invalid("Unknown credential") }
        let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:"io.github.harrychen501-debug.Garmean.developer" + (PulseRuntime.isPreview ? ".preview" : ""),
            kSecAttrAccount as String:name, kSecReturnData as String:true, kSecMatchLimit as String:kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard let key = try decoded(status: status, data: result as? Data) else { throw DeveloperError.invalid("未找到旧版密钥") }
        return key
    }
    static func generate() throws -> String {
        var bytes = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes) == errSecSuccess else { throw DeveloperError.invalid("Secure random generator unavailable") }
        return bytes.map { String(format:"%02x",$0) }.joined()
    }
}
