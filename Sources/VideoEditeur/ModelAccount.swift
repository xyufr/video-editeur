import AppKit
import SubtitleCore

/// Sign-in for the Claude and Codex command-line tools used for translation and AI.
/// Status comes from `claude auth status --json` / `codex login status`; signing in runs
/// `claude auth login` / `codex login` in Terminal, because the browser sign-in may need the terminal.
/// The app never sees or stores passwords or tokens.
enum ModelAccount {
    struct Status {
        let model: TranslationModel
        let path: String
        /// nil when the tool is missing or the status could not be read.
        let signedIn: Bool?
        let detail: String
    }

    static func path(_ model: TranslationModel,_ tools: ToolSettings) -> String { model == .codex ? tools.codex : tools.claude }

    /// Runs a short command and returns (exit status, stdout + stderr). Blocking; call off the main thread.
    static func run(_ executable: String,_ arguments: [String],timeout: TimeInterval=20) -> (Int32,String)? {
        let process=Process(); process.executableURL=URL(fileURLWithPath:executable); process.arguments=arguments
        var env=ProcessInfo.processInfo.environment
        env["PATH"]="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:"+(env["PATH"] ?? "")
        process.environment=env
        let output=Pipe(); process.standardOutput=output; process.standardError=output; process.standardInput=FileHandle.nullDevice
        let done=DispatchSemaphore(value:0); process.terminationHandler={ _ in done.signal() }
        do { try process.run() } catch { return nil }
        var data=Data()
        let reader=DispatchQueue(label:"account.status.read"); let finished=DispatchSemaphore(value:0)
        reader.async { data=output.fileHandleForReading.readDataToEndOfFile(); finished.signal() }
        if done.wait(timeout:.now()+timeout) == .timedOut { process.terminate(); _=done.wait(timeout:.now()+2); return nil }
        _=finished.wait(timeout:.now()+2)
        return (process.terminationStatus,String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
    }

    static func status(_ model: TranslationModel,_ tools: ToolSettings) -> Status {
        let path=path(model,tools)
        guard FileManager.default.isExecutableFile(atPath:path) else {
            return Status(model:model,path:path,signedIn:nil,detail:L("找不到 {0}：{1}\n请在设置中修正路径",[model.title,path]))
        }
        switch model {
        case .claude:
            guard let (_,text)=run(path,["auth","status","--json"]),
                  let start=text.firstIndex(of:"{"),
                  let object=try? JSONSerialization.jsonObject(with:Data(text[start...].utf8)) as? [String:Any] else {
                return Status(model:model,path:path,signedIn:nil,detail:L("无法读取登录状态"))
            }
            let signedIn=object["loggedIn"] as? Bool ?? false
            let detail=["email","emailAddress","authMethod"].lazy.compactMap { object[$0] as? String }.first { !$0.isEmpty && $0 != "none" } ?? ""
            return Status(model:model,path:path,signedIn:signedIn,detail:signedIn ? detail : "")
        case .codex:
            guard let (code,text)=run(path,["login","status"]) else { return Status(model:model,path:path,signedIn:nil,detail:L("无法读取登录状态")) }
            let line=text.split(separator:"\n").last.map(String.init) ?? ""
            let signedIn=code == 0 && !line.localizedCaseInsensitiveContains("not logged in")
            let detail=line.range(of:"using ",options:.caseInsensitive).map { String(line[$0.upperBound...]) } ?? line
            return Status(model:model,path:path,signedIn:signedIn,detail:signedIn ? String(detail.prefix(60)) : "")
        }
    }

    /// Opens Terminal running the tool's own sign-in command.
    static func openSignIn(_ model: TranslationModel,_ tools: ToolSettings) throws {
        let path=path(model,tools)
        guard FileManager.default.isExecutableFile(atPath:path) else { throw SubtitleError.invalid(L("找不到 {0}：{1}\n请在设置中修正路径",[model.title,path])) }
        func quoted(_ s: String) -> String { "'"+s.replacingOccurrences(of:"'",with:"'\\''")+"'" }
        let command=model == .claude ? quoted(path)+" auth login" : quoted(path)+" login"
        let script="""
        #!/bin/zsh
        clear
        echo \(quoted(L("字幕工坊 · 登录 {0}",[model.title])))
        echo
        \(command)
        echo
        echo \(quoted(L("完成后回到字幕工坊即可，可以关闭此窗口。")))

        """
        let folder=supportDirectory.appendingPathComponent("login")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file=folder.appendingPathComponent("login-\(model.rawValue).command")
        try Data(script.utf8).write(to:file,options:.atomic)
        guard chmod(file.path,0o700) == 0 else { throw SubtitleError.invalid(L("无法打开终端登录")) }
        let terminal=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.Terminal") ?? URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app")
        let configuration=NSWorkspace.OpenConfiguration(); configuration.activates=true
        NSWorkspace.shared.open([file],withApplicationAt:terminal,configuration:configuration,completionHandler:nil)
    }

    /// Which model an error message asks the user to sign in to, if any.
    static func modelNeedingSignIn(_ message: String) -> TranslationModel? {
        let lower=message.lowercased()
        let signIn=["login","log in","logged in","authenticat","oauth","expired","unauthorized","401","sign in","/login","登录"].contains { lower.contains($0) }
        guard signIn else { return nil }
        if lower.contains("claude") { return .claude }
        if lower.contains("codex") { return .codex }
        return nil
    }
}

private var signInWatch=UUID()

extension EditorController {
    @objc func showAccounts() {
        statusLabel.stringValue=L("正在检查登录状态…")
        let tools=ToolSettings.current
        DispatchQueue.global(qos:.userInitiated).async {
            let statuses=[TranslationModel.claude,.codex].map { ModelAccount.status($0,tools) }
            DispatchQueue.main.async { [weak self] in self?.presentAccounts(statuses,tools:tools) }
        }
    }
    /// One AI account for translation and AI editing: pick Claude or Codex, see whether it is signed in, sign in.
    func presentAccounts(_ statuses: [ModelAccount.Status],tools: ToolSettings) {
        statusLabel.stringValue=""
        let models=statuses.map(\.model)
        func summary(_ s: ModelAccount.Status) -> String {
            guard let signedIn=s.signedIn else { return L("找不到 {0}，请在设置中修正路径",[s.model.title]) }
            return signedIn ? L("已登录")+(s.detail.isEmpty ? "" : " · "+s.detail) : L("未登录")
        }
        let alert=NSAlert(); alert.messageText=L("AI 账户")
        alert.informativeText=L("字幕翻译和 AI 剪辑都使用这里选择的账户。")
        alert.addButton(withTitle:L("完成"))
        let loginButton=alert.addButton(withTitle:L("登录"))
        alert.addButton(withTitle:L("取消")).keyEquivalent="\u{1b}"
        let box=NSView(frame:NSRect(x:0,y:0,width:300,height:54))
        let state=label("",size:12); state.frame=NSRect(x:0,y:0,width:300,height:20); state.lineBreakMode = .byTruncatingTail
        var selected=max(0,models.firstIndex(of:tools.model) ?? 0)
        func update() {
            let s=statuses[selected]; state.stringValue=summary(s); state.toolTip=summary(s)
            loginButton.title=s.signedIn == true ? L("重新登录") : L("登录")
            loginButton.isEnabled=FileManager.default.isExecutableFile(atPath:s.path)
        }
        let choice=ActionPopUp(frame:NSRect(x:0,y:26,width:300,height:26),items:models.map(\.title)) {}
        choice.actionBlock={ [weak choice] in selected=max(0,choice?.indexOfSelectedItem ?? 0); update() }
        choice.selectItem(at:selected); choice.setAccessibilityLabel(L("AI 账户"))
        box.addSubview(choice); box.addSubview(state); alert.accessoryView=box
        update()
        let response=alert.runModal()
        guard response != .alertThirdButtonReturn else { return }
        let model=models[selected]
        if model != tools.model { var next=ToolSettings.current; next.model=model; ToolSettings.current=next }
        if response == .alertSecondButtonReturn { signIn(model,wasSignedIn:statuses[selected].signedIn == true) }
        else { statusLabel.stringValue=L("AI 账户：{0} · {1}",[model.title,summary(statuses[selected])]) }
    }
    /// Opens the sign-in in Terminal and watches for it to finish (up to 10 minutes).
    func signIn(_ model: TranslationModel,tools: ToolSettings=ToolSettings.current,wasSignedIn: Bool=false) {
        do { try ModelAccount.openSignIn(model,tools) } catch { showError(error); return }
        let watch=UUID(); signInWatch=watch
        statusLabel.stringValue=L("请在终端中完成 {0} 登录…",[model.title])
        // Already signed in: the status cannot show when switching accounts finishes.
        guard !wasSignedIn else { return }
        DispatchQueue.global(qos:.utility).async {
            let deadline=Date().addingTimeInterval(600)
            while Date()<deadline {
                Thread.sleep(forTimeInterval:3)
                var current=false
                DispatchQueue.main.sync { current=signInWatch == watch }
                guard current else { return }
                if ModelAccount.status(model,tools).signedIn == true {
                    DispatchQueue.main.async { [weak self] in
                        guard let self,signInWatch == watch else { return }
                        self.statusLabel.stringValue=L("{0} 已登录，可以重试",[model.title])
                        NSApp.requestUserAttention(.informationalRequest)
                    }
                    return
                }
            }
        }
    }
}
