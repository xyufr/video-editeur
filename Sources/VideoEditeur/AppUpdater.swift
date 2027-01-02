import AppKit
import CryptoKit
import Security
import SubtitleCore

/// A verified new copy of the app, waiting in a temporary folder on the same volume as the installed one.
struct StagedUpdate {
    var app: URL
    var folder: URL
    func discard() { try? FileManager.default.removeItem(at:folder) }
}

/// Downloads, verifies and installs a release. Nothing here shows UI; callbacks arrive on a background queue.
final class UpdateInstaller {
    private let session: URLSession
    private let allowsFiles: Bool
    private let lock=NSLock()
    private var cancelled=false
    private var task: URLSessionTask?
    private var observation: NSKeyValueObservation?

    init(allowsFiles: Bool=false) {
        let configuration=URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest=30
        configuration.httpAdditionalHeaders=["User-Agent":"VideoEditeur"]
        session=URLSession(configuration:configuration); self.allowsFiles=allowsFiles
    }
    deinit { session.invalidateAndCancel() }

    static var currentVersion: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled=true; let running=task; lock.unlock(); running?.cancel() }
    private func start(_ new: URLSessionTask) {
        lock.lock(); task=new; let stop=cancelled; lock.unlock()
        if stop { new.cancel() }
        new.resume()
    }

    func latestRelease(feed: URL=AppRelease.feed,completion: @escaping (Result<AppRelease,Error>)->Void) {
        var request=URLRequest(url:feed,cachePolicy:.reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        let allowsFiles=self.allowsFiles
        start(session.dataTask(with:request) { data,response,error in
            completion(Result {
                if let error { throw error }
                try Self.checkStatus(response)
                do { return try AppRelease.parse(data ?? Data(),allowsFiles:allowsFiles) }
                catch { throw SubtitleError.invalid(L("发布信息不完整，无法自动更新。")) }
            })
        })
    }

    /// Checks that the running copy can be replaced before anything is downloaded.
    static func checkReplaceable(_ target: URL) throws {
        // Gatekeeper runs a quarantined app from a random read-only location; the real file cannot be found from there.
        guard target.pathExtension == "app",!target.path.contains("/AppTranslocation/") else {
            throw SubtitleError.invalid(L("请先把应用移到“应用程序”文件夹并重新打开，再进行更新。"))
        }
        guard FileManager.default.isWritableFile(atPath:target.deletingLastPathComponent().path),FileManager.default.isWritableFile(atPath:target.path) else {
            throw SubtitleError.invalid(L("没有权限替换当前应用，请移到可写入的文件夹，或手动下载新版本。"))
        }
    }

    func prepare(_ release: AppRelease,replacing target: URL,progress: @escaping (Double)->Void,completion: @escaping (Result<StagedUpdate,Error>)->Void) {
        let folder: URL
        do {
            try Self.checkReplaceable(target)
            folder=try FileManager.default.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:target,create:true)
        } catch { completion(.failure(error)); return }
        let download=session.downloadTask(with:release.package) { [self] file,response,error in
            let result=Result<StagedUpdate,Error> {
                if let error { throw error }
                try Self.checkStatus(response)
                guard let file else { throw SubtitleError.invalid(L("下载更新失败。")) }
                // The downloaded file is removed when this handler returns, so everything happens here.
                guard try Self.sha256(file) == release.sha256 else { throw SubtitleError.invalid(L("下载的更新未通过校验，已丢弃。")) }
                let app=try Self.unpack(file,into:folder)
                try Self.verify(app,version:release.version)
                if isCancelled { throw CancellationError() }
                return StagedUpdate(app:app,folder:folder)
            }
            if case .failure=result { try? FileManager.default.removeItem(at:folder) }
            completion(result)
        }
        observation=download.progress.observe(\.fractionCompleted) { value,_ in progress(value.fractionCompleted) }
        start(download)
    }

    private static func checkStatus(_ response: URLResponse?) throws {
        guard let http=response as? HTTPURLResponse,http.statusCode != 200 else { return }
        throw SubtitleError.invalid(L("更新服务器返回错误（{0}），请稍后再试。",[String(http.statusCode)]))
    }
    private static func sha256(_ file: URL) throws -> String {
        let handle=try FileHandle(forReadingFrom:file); defer { try? handle.close() }
        var hash=SHA256()
        while let chunk=try handle.read(upToCount:1<<20),!chunk.isEmpty { hash.update(data:chunk) }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
    private static func unpack(_ archive: URL,into folder: URL) throws -> URL {
        let damaged=SubtitleError.invalid(L("更新包无法解压或内容不正确。"))
        let output=folder.appendingPathComponent("new",isDirectory:true)
        let process=Process(); process.executableURL=URL(fileURLWithPath:"/usr/bin/ditto")
        process.arguments=["-x","-k",archive.path,output.path]
        process.standardOutput=FileHandle.nullDevice; process.standardError=FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw damaged }
        let apps=try FileManager.default.contentsOfDirectory(at:output,includingPropertiesForKeys:nil).filter { $0.pathExtension == "app" }
        guard apps.count == 1 else { throw damaged }
        return apps[0]
    }
    /// The new copy must be this app, in the announced version (otherwise it would be offered again forever),
    /// run on this macOS, and have an intact code signature.
    private static func verify(_ app: URL,version: AppVersion) throws {
        let damaged=SubtitleError.invalid(L("更新包无法解压或内容不正确。"))
        guard let bundle=Bundle(url:app),bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              let found=(bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String).flatMap(AppVersion.init),found == version,
              let executable=bundle.executablePath,FileManager.default.isExecutableFile(atPath:executable) else { throw damaged }
        if let minimum=(bundle.object(forInfoDictionaryKey:"LSMinimumSystemVersion") as? String)?.split(separator:".").compactMap({ Int($0) }),let major=minimum.first {
            let needed=OperatingSystemVersion(majorVersion:major,minorVersion:minimum.count > 1 ? minimum[1] : 0,patchVersion:minimum.count > 2 ? minimum[2] : 0)
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(needed) else {
                throw SubtitleError.invalid(L("新版本需要 macOS {0} 或更高版本。",[minimum.map(String.init).joined(separator:".")]))
            }
        }
        var code: SecStaticCode?
        let flags=SecCSFlags(rawValue:kSecCSCheckAllArchitectures|kSecCSCheckNestedCode|kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL,[],&code) == errSecSuccess,let code,
              SecStaticCodeCheckValidity(code,flags,nil) == errSecSuccess else { throw damaged }
    }

    /// Swaps the apps by renaming. If the new one cannot be put in place the old one is moved back.
    static func install(_ staged: StagedUpdate,replacing target: URL) throws {
        let files=FileManager.default,old=staged.folder.appendingPathComponent("old.app")
        do {
            try files.moveItem(at:target,to:old)
            do { try files.moveItem(at:staged.app,to:target) }
            catch { try files.moveItem(at:old,to:target); throw error }
        } catch {
            throw SubtitleError.invalid(L("无法替换应用：{0}",[error.localizedDescription]))
        }
        staged.discard()
    }
    /// Opens `app` (and a project) once this process has ended.
    static func relaunchAfterExit(_ app: URL,opening project: URL?=nil) throws {
        let process=Process(); process.executableURL=URL(fileURLWithPath:"/bin/sh")
        // Paths are passed as arguments, never as shell text. Gives up after about a minute.
        let script="pid=$1; app=$2; shift 2; n=0; while kill -0 \"$pid\" 2>/dev/null; do n=$((n+1)); [ $n -gt 300 ] && exit 1; sleep 0.2; done; exec /usr/bin/open -a \"$app\" \"$@\""
        process.arguments=["-c",script,"update",String(ProcessInfo.processInfo.processIdentifier),app.path]+(project.map { [$0.path] } ?? [])
        process.standardInput=FileHandle.nullDevice; process.standardOutput=FileHandle.nullDevice; process.standardError=FileHandle.nullDevice
        try process.run()
    }
}

/// Update menu items, dialogs and the daily automatic check.
final class UpdateController: NSObject {
    static let automaticKey="update.automatic", lastCheckKey="update.lastCheck", skippedKey="update.skippedVersion"
    static var isAutomatic: Bool { UserDefaults.standard.object(forKey:automaticKey) as? Bool ?? true }
    private unowned let editor: EditorController
    private var installer: UpdateInstaller?
    private var lastAttempt: Date?
    private var pending: StagedUpdate?
    private var sheet: NSWindow?

    init(editor: EditorController) { self.editor=editor }

    @objc func toggleAutomatic(_ sender: NSMenuItem) {
        let on = !Self.isAutomatic
        UserDefaults.standard.set(on,forKey:Self.automaticKey); sender.state=on ? .on : .off
        if on { checkAutomatically() }
    }
    @objc func checkNow() { check(manual:true) }

    /// Called at launch and when the app becomes active: at most one successful check a day, one attempt an hour.
    func checkAutomatically() {
        let now=Date()
        guard Self.isAutomatic,AppUpdatePolicy.isDue(lastCheck:UserDefaults.standard.object(forKey:Self.lastCheckKey) as? Date,now:now),
              lastAttempt.map({ now.timeIntervalSince($0) > 3600 }) ?? true else { return }
        check(manual:false)
    }
    private func check(manual: Bool) {
        if installer != nil {
            if manual { editor.statusLabel.stringValue=L("正在检查更新…") }
            return
        }
        guard let current=UpdateInstaller.currentVersion else {
            if manual { failed(SubtitleError.invalid(L("无法读取当前应用版本。"))) }
            return
        }
        lastAttempt=Date()
        if manual { editor.statusLabel.stringValue=L("正在检查更新…") }
        let installer=UpdateInstaller(); self.installer=installer
        installer.latestRelease { result in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.installer=nil
                switch result {
                case .failure(let error): if manual { self.editor.statusLabel.stringValue=""; self.failed(error) }
                case .success(let release):
                    // A version that could not be shown now is offered again in an hour, not tomorrow.
                    if self.found(release,current:current,manual:manual) { UserDefaults.standard.set(Date(),forKey:Self.lastCheckKey) }
                }
            }
        }
    }
    /// The search field has the focus after launch, so only a field with text counts as typing.
    private var isTyping: Bool { (NSApp.keyWindow?.firstResponder as? NSText)?.string.isEmpty == false }
    /// Returns false when a new version was only mentioned in the status bar because the user is occupied.
    private func found(_ release: AppRelease,current: AppVersion,manual: Bool) -> Bool {
        guard AppUpdatePolicy.offers(release.version,current:current,skipped:manual ? nil : UserDefaults.standard.string(forKey:Self.skippedKey)) else {
            guard manual else { return true }
            editor.statusLabel.stringValue=L("已是最新版本（{0}）",[current.description])
            let alert=NSAlert(); alert.messageText=L("已是最新版本"); alert.informativeText=L("当前版本 {0}。",[current.description]); alert.addButton(withTitle:L("好")); alert.runModal()
            return true
        }
        editor.statusLabel.stringValue=L("发现新版本 {0}，可在应用菜单中选择“检查更新…”安装",[release.version.description])
        // An unrequested dialog must not catch keys meant for a text field or interrupt a task, dialog or playback.
        if !manual,editor.busy || NSApp.modalWindow != nil || editor.view.window?.attachedSheet != nil || isTyping
            || editor.previewStage.isInFullScreenMode || editor.player.rate != 0 { return false }
        offer(release,current:current); return true
    }
    private func offer(_ release: AppRelease,current: AppVersion) {
        let alert=NSAlert(); alert.messageText=L("发现新版本 {0}",[release.version.description])
        alert.informativeText=L("当前版本 {0}。下载完成后应用会退出并重新打开；未保存的工程会先询问是否保存。",[current.description])
        if !release.notes.isEmpty {
            let scroll=NSTextView.scrollableTextView(); scroll.frame=NSRect(x:0,y:0,width:420,height:150); scroll.borderType = .bezelBorder
            if let text=scroll.documentView as? NSTextView { text.isRichText=false; text.string=release.notes; text.isEditable=false; text.font = .systemFont(ofSize:12); text.textContainerInset=NSSize(width:4,height:6) }
            alert.accessoryView=scroll
        }
        alert.addButton(withTitle:L("更新并重新打开")); alert.addButton(withTitle:L("稍后")).keyEquivalent="\u{1b}"; alert.addButton(withTitle:L("跳过此版本"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: download(release)
        case .alertThirdButtonReturn: UserDefaults.standard.set(release.version.description,forKey:Self.skippedKey); editor.statusLabel.stringValue=""
        default: break
        }
    }
    private func download(_ release: AppRelease) {
        guard !editor.busy else { editor.statusLabel.stringValue=L("请等待当前任务完成后再更新"); return }
        guard let window=editor.view.window,window.attachedSheet == nil,installer == nil else { return }
        let installer=UpdateInstaller(); self.installer=installer
        let bar=NSProgressIndicator(frame:NSRect(x:20,y:58,width:320,height:20)); bar.isIndeterminate=false; bar.maxValue=1
        let title=NSTextField(labelWithString:L("正在下载版本 {0}…",[release.version.description])); title.frame=NSRect(x:20,y:86,width:320,height:20)
        let cancel=ActionButton(L("取消"),action:{ [weak installer] in installer?.cancel() }); cancel.frame=NSRect(x:250,y:16,width:90,height:28); cancel.keyEquivalent="\u{1b}"
        let sheet=NSWindow(contentRect:NSRect(x:0,y:0,width:360,height:122),styleMask:[.titled],backing:.buffered,defer:false)
        sheet.isReleasedWhenClosed=false
        for view in [title,bar,cancel] as [NSView] { sheet.contentView?.addSubview(view) }
        self.sheet=sheet; window.beginSheet(sheet)
        installer.prepare(release,replacing:Bundle.main.bundleURL,progress:{ value in DispatchQueue.main.async { bar.doubleValue=value } }) { result in
            DispatchQueue.main.async { [weak self] in
                guard let self else { if case .success(let staged)=result { staged.discard() }; return }
                window.endSheet(sheet); sheet.orderOut(nil); self.sheet=nil
                let stopped=installer.isCancelled; self.installer=nil
                switch result {
                case .success(let staged):
                    if stopped { staged.discard(); self.editor.statusLabel.stringValue=L("已取消更新") } else { self.finish(staged) }
                case .failure(let error):
                    if stopped { self.editor.statusLabel.stringValue=L("已取消更新") } else { self.failed(error) }
                }
            }
        }
    }
    /// Quits through the normal path, so running tasks and unsaved projects are asked about first.
    private func finish(_ staged: StagedUpdate) {
        pending=staged
        NSApp.terminate(nil)
        // Still here: the user chose to keep working, or the app could not be replaced.
        if let left=pending { left.discard(); pending=nil; editor.statusLabel.stringValue=L("已取消更新") }
    }
    /// Last step before quitting. Returns false when the update failed and the app should stay open.
    func installPending() -> Bool {
        guard let staged=pending else { return true }
        pending=nil
        let app=Bundle.main.bundleURL
        do { try UpdateInstaller.install(staged,replacing:app) } catch { staged.discard(); failed(error); return false }
        do { try UpdateInstaller.relaunchAfterExit(app,opening:editor.projectURL) } catch { NSLog("Relaunch after update failed: \(error)") }
        return true
    }
    private func failed(_ error: Error) {
        let alert=NSAlert(); alert.alertStyle = .warning; alert.messageText=L("更新未完成"); alert.informativeText=error.localizedDescription
        alert.addButton(withTitle:L("好")); alert.addButton(withTitle:L("打开下载页面"))
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(AppRelease.page) }
    }
}

/// `--smoke-update [release.json]`: updates the app bundle this command runs from, without dialogs, then reopens it.
/// Run it from a throwaway copy. A local `release.json` may point to a `file:` package.
func runUpdateSmoke(feed: URL?) throws {
    guard let current=UpdateInstaller.currentVersion else { throw SubtitleError.invalid("No version in this bundle") }
    let installer=UpdateInstaller(allowsFiles:feed != nil),target=Bundle.main.bundleURL
    func wait<T>(_ body: (@escaping (Result<T,Error>)->Void)->Void) throws -> T {
        let done=DispatchSemaphore(value:0); var result: Result<T,Error>!
        body { result=$0; done.signal() }
        done.wait(); return try result.get()
    }
    let release=try wait { installer.latestRelease(feed:feed ?? AppRelease.feed,completion:$0) }
    guard AppUpdatePolicy.offers(release.version,current:current,skipped:nil) else { print("UPDATE_NONE current \(current) · latest \(release.version)"); return }
    let staged=try wait { installer.prepare(release,replacing:target,progress:{ _ in },completion:$0) }
    try UpdateInstaller.install(staged,replacing:target)
    guard !FileManager.default.fileExists(atPath:staged.folder.path) else { throw SubtitleError.invalid("Temporary update files left behind") }
    try UpdateInstaller.relaunchAfterExit(target)
    print("UPDATE_OK \(current) → \(release.version) · \(target.path)")
}
