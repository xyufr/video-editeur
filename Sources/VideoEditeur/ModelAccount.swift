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
            return Status(model:model,path:path,signedIn:nil,detail:L("找不到 {0}：{1}\n请在 AI 账户中修正路径",[model.title,path]))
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

    /// Models the installed Codex offers (`codex debug models`); empty when it cannot be read.
    static func codexModels(_ tools: ToolSettings) -> [CodexModelChoice] {
        guard FileManager.default.isExecutableFile(atPath:tools.codex), let (code,text)=run(tools.codex,["debug","models"]), code == 0 else { return [] }
        return CodexCatalog.parse(Data(text.utf8))
    }

    /// Opens Terminal running the tool's own sign-in command.
    static func openSignIn(_ model: TranslationModel,_ tools: ToolSettings) throws {
        let path=path(model,tools)
        guard FileManager.default.isExecutableFile(atPath:path) else { throw SubtitleError.invalid(L("找不到 {0}：{1}\n请在 AI 账户中修正路径",[model.title,path])) }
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
            let codexModels=ModelAccount.codexModels(tools)
            DispatchQueue.main.async { [weak self] in self?.presentAccounts(statuses,tools:tools,codexModels:codexModels) }
        }
    }
    /// One AI account for translation and AI editing: pick Claude or Codex, see whether it is signed in, sign in.
    func presentAccounts(_ statuses: [ModelAccount.Status],tools: ToolSettings,codexModels: [CodexModelChoice]=[]) {
        statusLabel.stringValue=""
        let models=statuses.map(\.model)
        func summary(_ s: ModelAccount.Status) -> String {
            guard let signedIn=s.signedIn else { return L("找不到 {0}，请在 AI 账户中修正路径",[s.model.title]) }
            return signedIn ? L("已登录")+(s.detail.isEmpty ? "" : " · "+s.detail) : L("未登录")
        }
        let alert=NSAlert(); alert.messageText=L("AI 账户")
        alert.informativeText=L("字幕翻译和 AI 剪辑都使用这里选择的账户。")
        alert.addButton(withTitle:L("完成"))
        let loginButton=alert.addButton(withTitle:L("登录"))
        alert.addButton(withTitle:L("取消")).keyEquivalent="\u{1b}"
        let box=NSView(frame:NSRect(x:0,y:0,width:300,height:136))
        let state=label("",size:12); state.frame=NSRect(x:0,y:84,width:300,height:20); state.lineBreakMode = .byTruncatingTail
        // Each model keeps its own command-line path; the field follows the selected model.
        var paths: [TranslationModel:String]=[.codex:tools.codex,.claude:tools.claude]
        let pathTitle=label(L("命令行路径"),size:11,color:muted); pathTitle.frame=NSRect(x:0,y:58,width:300,height:17)
        let pathField=NSTextField(string:""); pathField.frame=NSRect(x:0,y:32,width:300,height:24); pathField.lineBreakMode = .byTruncatingHead
        pathField.setAccessibilityLabel(L("命令行路径"))
        let claudeTitle=label(L("Claude 型号"),size:11,color:muted); claudeTitle.frame=NSRect(x:0,y:4,width:100,height:17)
        let claudeModel=NSPopUpButton(frame:NSRect(x:105,y:0,width:195,height:26),pullsDown:false)
        claudeModel.addItems(withTitles:ClaudeModel.allCases.map(\.title)); claudeModel.setAccessibilityLabel(L("Claude 型号"))
        claudeModel.toolTip=L("默认使用 Claude 命令行当前的默认模型")
        claudeModel.selectItem(at:ClaudeModel.allCases.firstIndex(of:tools.claudeModel) ?? 0)
        // Codex: "Default" (no -m, Codex's own default) first, then the models the installed Codex lists.
        let codexChoices=CodexCatalog.menu(codexModels,saved:tools.codexModel)
        let codexTitle=label(L("Codex 型号"),size:11,color:muted); codexTitle.frame=claudeTitle.frame
        let codexModel=NSPopUpButton(frame:claudeModel.frame,pullsDown:false)
        codexModel.addItems(withTitles:codexChoices.map { $0.slug.isEmpty ? L("默认") : $0.name }); codexModel.setAccessibilityLabel(L("Codex 型号"))
        codexModel.toolTip=L("默认使用 Codex 当前的默认模型（~/.codex/config.toml）")
        codexModel.selectItem(at:codexChoices.firstIndex { $0.slug == tools.codexModel } ?? 0)
        var selected=max(0,models.firstIndex(of:tools.model) ?? 0)
        func update() {
            let s=statuses[selected]; state.stringValue=summary(s); state.toolTip=summary(s)
            loginButton.title=s.signedIn == true ? L("重新登录") : L("登录")
            pathField.stringValue=paths[s.model] ?? ""
            claudeTitle.isHidden = s.model != .claude; claudeModel.isHidden = s.model != .claude
            codexTitle.isHidden = s.model != .codex; codexModel.isHidden = s.model != .codex
        }
        let choice=ActionPopUp(frame:NSRect(x:0,y:108,width:300,height:26),items:models.map(\.title)) {}
        choice.actionBlock={ [weak choice] in
            paths[models[selected]]=pathField.stringValue
            selected=max(0,choice?.indexOfSelectedItem ?? 0); update()
        }
        choice.selectItem(at:selected); choice.setAccessibilityLabel(L("AI 账户"))
        for v in [choice,state,pathTitle,pathField,claudeTitle,claudeModel,codexTitle,codexModel] as [NSView] { box.addSubview(v) }
        alert.accessoryView=box
        update()
        let response=alert.runModal()
        guard response != .alertThirdButtonReturn else { return }
        let model=models[selected]
        paths[model]=pathField.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        var next=ToolSettings.current
        next.model=model; next.codex=paths[.codex] ?? next.codex; next.claude=paths[.claude] ?? next.claude
        next.claudeModel=ClaudeModel.allCases[max(0,claudeModel.indexOfSelectedItem)]
        next.codexModel=codexChoices[max(0,codexModel.indexOfSelectedItem)].slug
        ToolSettings.current=next
        if response == .alertSecondButtonReturn { signIn(model,tools:next,wasSignedIn:statuses[selected].signedIn == true) }
        else if ModelAccount.path(model,next) == statuses[selected].path { statusLabel.stringValue=L("AI 账户：{0} · {1}",[model.title,summary(statuses[selected])]) }
        else {
            // A new path: check it again in the background.
            DispatchQueue.global(qos:.userInitiated).async {
                let status=ModelAccount.status(model,next)
                DispatchQueue.main.async { [weak self] in self?.statusLabel.stringValue=L("AI 账户：{0} · {1}",[model.title,summary(status)]) }
            }
        }
    }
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
