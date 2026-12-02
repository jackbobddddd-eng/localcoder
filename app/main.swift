// main.swift — LocalCoder.app
//
// A real Mac app for someone who has never opened a shell. Three things:
//
//   it sets itself up (Ollama + model) with a progress bar, once
//   it asks which folder to work on, with a normal Open panel
//   it is a chat window: type, get an answer, click Save to write files
//
// No menus to learn, no commands to type, no flags. Everything the command
// line tool does, behind buttons.

import Cocoa
import WebKit

// MARK: - setup state

enum SetupState {
    case checking
    case needOllama
    case installingOllama
    case needModel(String)
    case pullingModel(String, Double)
    case ready
    case failed(String)
}

final class Setup {
    static let shared = Setup()
    var state: SetupState = .checking
    private(set) var model = "qwen2.5-coder:7b"

    /// Is something answering on Ollama's port?
    func ollamaRunning() -> Bool {
        var running = false
        let sem = DispatchSemaphore(value: 0)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!)
        request.timeoutInterval = 3
        URLSession.shared.dataTask(with: request) { data, _, _ in
            running = (data != nil)
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 5)
        return running
    }

    func installedModels() -> [String] {
        guard let data = try? Data(contentsOf: URL(string: "http://127.0.0.1:11434/api/tags")!),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["name"] as? String }
    }

    /// Total RAM, used to choose a model the machine can actually run.
    static var ramGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    }

    static func chooseModel() -> String {
        let ram = ramGB
        if ram < 12 { return "qwen2.5-coder:1.5b" }
        if ram >= 24 { return "qwen2.5-coder:14b" }
        return "qwen2.5-coder:7b"
    }

    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.optional.arm64", &value, &size, nil, 0)
        return value == 1
    }

    static func ollamaInstalled() -> Bool {
        let paths = ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"]
        return paths.contains { FileManager.default.fileExists(atPath: $0) }
    }
}

// MARK: - a tiny process runner with streaming

final class Shell {
    typealias LineHandler = (String) -> Void

    /// Run a command, calling `onLine` for each line of output.
    static func run(_ launchPath: String, _ args: [String],
                    onLine: @escaping LineHandler,
                    onDone: @escaping (Int32) -> Void) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                DispatchQueue.main.async { onLine(String(line)) }
            }
        }
        proc.terminationHandler = { p in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { onDone(p.terminationStatus) }
        }
        do {
            try proc.run()
        } catch {
            DispatchQueue.main.async { onDone(-1) }
        }
    }
}

// MARK: - app delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = MainViewController()
        window = NSWindow(contentViewController: controller)
        window.title = "LocalCoder"
        window.setContentSize(NSSize(width: 900, height: 660))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

// top-level entry point (main.swift has no @main)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()

// MARK: - the one screen

final class MainViewController: NSViewController {
    // setup panel
    private let setupView = NSView()
    private let setupTitle = NSTextField(labelWithString: "Getting ready…")
    private let setupDetail = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let setupButton = NSButton(title: "Start", target: nil, action: nil)

    // chat panel
    private let chatView = NSView()
    private let folderLabel = NSTextField(labelWithString: "No folder chosen")
    private let chooseButton = NSButton(title: "Choose Folder…", target: nil, action: nil)
    private let transcript = NSTextView()
    private let input = NSTextField()
    private let sendButton = NSButton(title: "Send", target: nil, action: nil)
    private let saveButton = NSButton(title: "Save Files", target: nil, action: nil)

    private var model = Setup.chooseModel()
    private var workingFolder: URL?
    private var lastReply = ""

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 660))
        buildSetupView()
        buildChatView()
        showSetup()
    }

    // MARK: setup UI

    private func buildSetupView() {
        setupView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(setupView)

        setupTitle.font = .systemFont(ofSize: 26, weight: .semibold)
        setupTitle.alignment = .center

        setupDetail.font = .systemFont(ofSize: 14)
        setupDetail.textColor = .secondaryLabelColor
        setupDetail.alignment = .center
        setupDetail.maximumNumberOfLines = 0
        setupDetail.lineBreakMode = .byWordWrapping

        progress.style = .bar
        progress.isIndeterminate = false
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true

        setupButton.bezelStyle = .rounded
        setupButton.target = self
        setupButton.action = #selector(setupButtonTapped)

        let stack = NSStackView(views: [setupTitle, setupDetail, progress, setupButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        setupView.addSubview(stack)

        NSLayoutConstraint.activate([
            setupView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            setupView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            setupView.topAnchor.constraint(equalTo: view.topAnchor),
            setupView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: setupView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: setupView.centerYAnchor),
            stack.widthAnchor.constraint(equalToConstant: 520),
            progress.widthAnchor.constraint(equalToConstant: 420),
            setupButton.widthAnchor.constraint(equalToConstant: 200),
        ])
    }

    // MARK: chat UI

    private func buildChatView() {
        chatView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chatView)
        NSLayoutConstraint.activate([
            chatView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chatView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            chatView.topAnchor.constraint(equalTo: view.topAnchor),
            chatView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        folderLabel.font = .systemFont(ofSize: 13, weight: .medium)
        folderLabel.lineBreakMode = .byTruncatingMiddle

        chooseButton.bezelStyle = .rounded
        chooseButton.target = self
        chooseButton.action = #selector(chooseFolder)

        transcript.isEditable = false
        transcript.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        transcript.textContainerInset = NSSize(width: 12, height: 12)
        transcript.isVerticallyResizable = true
        transcript.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = transcript
        scroll.translatesAutoresizingMaskIntoConstraints = false

        input.placeholderString = "Ask something about your folder…"
        input.font = .systemFont(ofSize: 14)
        input.target = self
        input.action = #selector(sendTapped)

        sendButton.bezelStyle = .rounded
        sendButton.keyEquivalent = "\r"
        sendButton.target = self
        sendButton.action = #selector(sendTapped)

        saveButton.bezelStyle = .rounded
        saveButton.target = self
        saveButton.action = #selector(saveTapped)
        saveButton.isEnabled = false

        let header = NSStackView(views: [folderLabel, chooseButton])
        header.orientation = .horizontal
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false

        let composer = NSStackView(views: [input, sendButton, saveButton])
        composer.orientation = .horizontal
        composer.spacing = 8
        composer.translatesAutoresizingMaskIntoConstraints = false

        chatView.addSubview(header)
        chatView.addSubview(scroll)
        chatView.addSubview(composer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: chatView.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: chatView.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: chatView.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: chatView.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: chatView.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -12),

            composer.leadingAnchor.constraint(equalTo: chatView.leadingAnchor, constant: 16),
            composer.trailingAnchor.constraint(equalTo: chatView.trailingAnchor, constant: -16),
            composer.bottomAnchor.constraint(equalTo: chatView.bottomAnchor, constant: -14),
            input.widthAnchor.constraint(greaterThanOrEqualToConstant: 400),
        ])
    }

    private func showSetup() {
        setupView.isHidden = false
        chatView.isHidden = true
        beginSetupCheck()
    }

    private func showChat() {
        setupView.isHidden = true
        chatView.isHidden = false
        append("LocalCoder is ready. Choose a folder, then ask a question.\n")
    }

    // MARK: setup flow

    private func beginSetupCheck() {
        if !Setup.isAppleSilicon {
            fail("This app needs an Apple Silicon Mac (M1 or later). "
                 + "An Intel Mac is too slow to run the model.")
            return
        }
        if Setup.ramGB < 8 {
            fail("This Mac has \(Setup.ramGB) GB of memory. The model needs at least 8 GB.")
            return
        }
        model = Setup.chooseModel()

        if Setup.ollamaInstalled() && Setup.shared.ollamaRunning() {
            checkModel()
        } else if Setup.ollamaInstalled() {
            setupTitle.stringValue = "Starting the engine…"
            setupDetail.stringValue = "Ollama is installed but not running."
            setupButton.isHidden = false
            setupButton.title = "Start It"
            setupButton.action = #selector(startOllamaTapped)
        } else {
            setupTitle.stringValue = "One-time setup"
            setupDetail.stringValue =
                "LocalCoder needs a small program called Ollama to run the AI on "
                + "this Mac. It is free and takes about a minute.\n\n"
                + "After that it downloads the model (\(model), about 4.7 GB) once."
            setupButton.isHidden = false
            setupButton.title = "Install Ollama"
            setupButton.action = #selector(installOllamaTapped)
        }
    }

    @objc private func installOllamaTapped() {
        setupButton.isHidden = true
        progress.isHidden = false
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        setupTitle.stringValue = "Installing Ollama…"
        setupDetail.stringValue = "A system dialog may ask for your password. "
            + "That is macOS installing the helper, not this app."

        // Homebrew first if present, otherwise the official installer.
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .first { FileManager.default.fileExists(atPath: $0) }

        if let brew {
            Shell.run(brew, ["install", "ollama"], onLine: { line in
                if !line.isEmpty { self.setupDetail.stringValue = line }
            }, onDone: { code in
                self.progress.stopAnimation(nil)
                if code == 0 {
                    self.startOllama()
                } else {
                    self.fail("Homebrew could not install Ollama. "
                              + "Install it from ollama.com, then reopen this app.")
                }
            })
        } else {
            // The official installer needs a shell; ask for admin rights.
            let script = "curl -fsSL https://ollama.com/install.sh | sh"
            let escaped = script.replacingOccurrences(of: "\"", with: "\\\"")
            let apple = "do shell script \"\(escaped)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: apple)?.executeAndReturnError(&error)
            progress.stopAnimation(nil)
            if error != nil {
                fail("Ollama could not be installed automatically. "
                     + "Download it from ollama.com, install it, then reopen LocalCoder.")
            } else {
                startOllama()
            }
        }
    }

    @objc private func startOllamaTapped() {
        startOllama()
    }

    private func startOllama() {
        setupTitle.stringValue = "Starting the engine…"
        progress.isHidden = false
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        let path = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"]
            .first { FileManager.default.fileExists(atPath: $0) } ?? "ollama"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["serve"]
        try? proc.run()
        waitForOllama(attempts: 30)
    }

    private func waitForOllama(attempts: Int) {
        if Setup.shared.ollamaRunning() {
            progress.stopAnimation(nil)
            progress.isHidden = true
            checkModel()
            return
        }
        if attempts <= 0 {
            fail("The engine did not start. Try opening Ollama from Applications, "
                 + "then reopen LocalCoder.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.waitForOllama(attempts: attempts - 1)
        }
    }

    private func checkModel() {
        let have = Setup.shared.installedModels()
        if have.contains(where: { $0.hasPrefix(model) }) {
            ready()
            return
        }
        setupTitle.stringValue = "Downloading the AI"
        setupDetail.stringValue = "\(model) — about 4.7 GB, once. "
            + "This is the slow part; it is a normal download."
        progress.isHidden = false
        progress.isIndeterminate = false
        progress.doubleValue = 0
        setupButton.isHidden = true
        pullModel()
    }

    private func pullModel() {
        let path = ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"]
            .first { FileManager.default.fileExists(atPath: $0) } ?? "ollama"
        var buffer = ""
        Shell.run(path, ["pull", model], onLine: { line in
            buffer += line + "\n"
            // ollama prints percentages like "pulling manifest" then "45%"
            if let match = line.range(of: #"(\d{1,3})%"#, options: .regularExpression) {
                let digits = line[match].dropLast()
                if let pct = Double(digits) {
                    self.progress.doubleValue = pct / 100.0
                    self.setupDetail.stringValue = "\(self.model) — \(Int(pct))%"
                }
            } else if !line.isEmpty, line.count < 80 {
                self.setupDetail.stringValue = line
            }
        }, onDone: { code in
            if code == 0 {
                self.ready()
            } else {
                self.fail("The download did not finish. Check your internet "
                          + "connection, then reopen LocalCoder to resume.")
            }
        })
    }

    private func ready() {
        setupTitle.stringValue = "Ready"
        setupDetail.stringValue = "LocalCoder is set up. Everything runs on this Mac."
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.showChat()
        }
    }

    private func fail(_ message: String) {
        setupTitle.stringValue = "Something needs fixing"
        setupDetail.stringValue = message
        progress.isHidden = true
        setupButton.isHidden = false
        setupButton.title = "Try Again"
        setupButton.action = #selector(retryTapped)
    }

    @objc private func retryTapped() {
        setupButton.isHidden = true
        beginSetupCheck()
    }

    @objc private func setupButtonTapped() {
        beginSetupCheck()
    }

    // MARK: chat

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Which folder should LocalCoder work on?"
        if panel.runModal() == .OK, let url = panel.url {
            workingFolder = url
            folderLabel.stringValue = url.path
            append("\nFolder: \(url.path)\n")
        }
    }

    private func append(_ text: String) {
        transcript.textStorage?.append(NSAttributedString(
            string: text,
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                         .foregroundColor: NSColor.labelColor]))
        transcript.scrollToEndOfDocument(nil)
    }

    @objc private func sendTapped() {
        let question = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard let folder = workingFolder else {
            chooseFolder()
            return
        }
        input.stringValue = ""
        append("\nYou: \(question)\n\n")
        sendButton.isEnabled = false

        let context = FileContext.gather(folder: folder, question: question)
        let prompt = "Project files:\n\(context)\n\nQuestion: \(question)"

        let body: [String: Any] = [
            "model": model,
            "prompt": prompt,
            "stream": false,
            "system": FileContext.systemPrompt,
            "options": ["temperature": 0.2, "num_ctx": 8192],
        ]
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/generate")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 600

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async {
                self.sendButton.isEnabled = true
                if let error {
                    self.append("Could not reach the engine: \(error.localizedDescription)\n")
                    return
                }
                guard let data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let reply = obj["response"] as? String else {
                    self.append("The engine sent something unexpected.\n")
                    return
                }
                self.lastReply = reply
                self.append(reply + "\n")
                self.saveButton.isEnabled = reply.contains("### FILE:")
            }
        }.resume()
    }

    @objc private func saveTapped() {
        guard let folder = workingFolder else { return }
        let files = FileContext.parseBlocks(lastReply)
        if files.isEmpty {
            append("\nNo files to save.\n")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save \(files.count) file(s)?"
        alert.informativeText = files.map { "• \($0.path)" }.joined(separator: "\n")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        for file in files {
            let target = folder.appendingPathComponent(file.path)
            guard target.standardizedFileURL.path.hasPrefix(
                folder.standardizedFileURL.path) else {
                append("\nSkipped \(file.path): outside the folder.\n")
                continue
            }
            try? FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? file.body.write(to: target, atomically: true, encoding: .utf8)
            append("Saved \(file.path)\n")
        }
    }
}

// MARK: - reading the folder

enum FileContext {
    static let systemPrompt = """
    You are LocalCoder, a coding assistant running on the user's own Mac.
    Answer with code and short explanations. No filler, no praise.
    When you write a file, output the complete file in a fenced block and put
    the path on the line above it as:  ### FILE: path/to/file
    Prefer the standard library. If a request is ambiguous, pick the most
    reasonable reading and say which in one line.
    """

    static let skipDirs: Set<String> = [".git", "node_modules", "__pycache__",
                                        ".venv", "venv", "dist", "build",
                                        ".build", "target", ".next"]
    static let secrets = ["secret", "credential", ".env", "id_rsa", ".pem", ".key"]

    /// Files most likely to matter, scored by name overlap with the question.
    static func gather(folder: URL, question: String) -> String {
        let words = Set(question.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" })
            .filter { $0.count > 2 }.map(String.init))

        var scored: [(Int, String, String)] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder,
                                             includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        else { return "" }

        var count = 0
        for case let url as URL in enumerator {
            if count > 500 { break }
            let name = url.lastPathComponent
            if skipDirs.contains(name) { enumerator.skipDescendants(); continue }
            if secrets.contains(where: { name.lowercased().contains($0) }) { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize, size < 200_000 else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            count += 1

            let rel = url.path.replacingOccurrences(of: folder.path + "/", with: "")
            var score = 0
            for w in words where rel.lowercased().contains(w) { score += 10 }
            for w in words { score += min(text.lowercased().components(separatedBy: w).count - 1, 4) }
            scored.append((score, rel, text))
        }

        scored.sort { $0.0 > $1.0 }
        var out = ""
        var used = 0
        for (score, rel, text) in scored {
            if score <= 0 && !out.isEmpty { continue }
            let chunk = "\n### FILE: \(rel)\n```\n\(text.prefix(12000))\n```\n"
            if used + chunk.count > 120_000 { continue }
            out += chunk
            used += chunk.count
            if used > 100_000 { break }
        }
        return out
    }

    struct Block { let path: String; let body: String }

    static func parseBlocks(_ reply: String) -> [Block] {
        var blocks: [Block] = []
        let lines = reply.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("### FILE:") {
                let path = line.replacingOccurrences(of: "### FILE:", with: "")
                    .trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                // skip the opening fence
                if i < lines.count && lines[i].hasPrefix("```") { i += 1 }
                while i < lines.count && !lines[i].hasPrefix("```") {
                    body.append(lines[i])
                    i += 1
                }
                if !path.isEmpty {
                    blocks.append(Block(path: path, body: body.joined(separator: "\n") + "\n"))
                }
            }
            i += 1
        }
        return blocks
    }
}
