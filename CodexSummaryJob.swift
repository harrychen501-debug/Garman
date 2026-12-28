import Foundation

/// Pass the exact reviewed text over stdin. No history paths, band identifier or
/// health records in arguments. An unlinked descriptor avoids pipe capacity
/// limits and never leaves a named input file while the CLI is running.
struct CodexSummaryJob {
  let process: Process
  let directory: URL
  let answer: URL

  init(
    executable: URL, packet: AnalysisPacket, temporary: URL = FileManager.default.temporaryDirectory
  ) throws {
    let fm = FileManager.default
    let data = Data(packet.input.utf8)
    guard packet.hasEvidence, !packet.instructions.isEmpty, !data.isEmpty, data.count <= 131072 else {
      throw CocoaError(.fileReadTooLarge)
    }
    let dir = temporary.appendingPathComponent("Garmean-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    directory = dir
    answer = dir.appendingPathComponent("answer.txt")
    let job = Process()
    process = job
    do {
      let spool = dir.appendingPathComponent("input")
      guard
        fm.createFile(atPath: spool.path, contents: data, attributes: [.posixPermissions: 0o600])
      else { throw CocoaError(.fileWriteUnknown) }
      let input = try FileHandle(forReadingFrom: spool)
      try fm.removeItem(at: spool)
      job.standardInput = input
      job.executableURL = executable
      job.currentDirectoryURL = dir
      job.environment = [
        "HOME": fm.homeDirectoryForCurrentUser.path, "USER": NSUserName(),
        "TMPDIR": temporary.path, "LANG": "en_US.UTF-8",
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
      ]
      let disabled = [
        "apps", "plugins", "remote_plugin", "hooks", "memories", "shell_tool",
        "shell_snapshot", "unified_exec", "multi_agent", "multi_agent_v2",
        "image_generation", "view_image", "sleep_tool", "goals", "browser_use",
        "computer_use", "default_mode_request_user_input", "code_mode_host",
      ]
      job.arguments =
        [
          "--no-daemon", "-a", "never", "exec", "--ephemeral", "--skip-git-repo-check",
          "--model", "gpt-6.3-astra", "-c", "model_reasoning_effort=\"ultra\"",
          "--ignore-user-config", "--sandbox", "read-only", "--color", "never",
          "-c", "web_search=\"disabled\"", "-c", "mcp_servers={}", "-c", "project_doc_max_bytes=0",
        ]
        + disabled.flatMap { ["-c", "features.\($0)=false"] }
        + ["--output-last-message", answer.path, "-"]
      job.standardOutput = FileHandle.nullDevice
      job.standardError = FileHandle.nullDevice
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }
  func start() throws {
    defer { try? (process.standardInput as? FileHandle)?.close() }
    do { try process.run() } catch {
      try? FileManager.default.removeItem(at: directory)
      throw error
    }
  }
  static func finish(_ url: URL, success: Bool) -> String? {
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    guard success,
      let meta = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
      ]),
      meta.isRegularFile == true, meta.isSymbolicLink != true, (meta.fileSize ?? Int.max) <= 65536,
      let text = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(
        in: .whitespacesAndNewlines),
      !text.isEmpty
    else { return nil }
    return text
  }
}
