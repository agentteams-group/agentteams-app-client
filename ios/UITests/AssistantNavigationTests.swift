import XCTest

final class AssistantNavigationTests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor
    func testPrivacyBeforeSignIn() throws {
        let app = XCUIApplication()
        app.launch()
        let policy = app.buttons["隐私政策"]
        if app.buttons["账号与连接"].waitForExistence(timeout: 2) { throw XCTSkip("Requires a signed-out simulator") }
        XCTAssertTrue(policy.waitForExistence(timeout: 10))
        policy.tap()
        XCTAssertTrue(app.buttons["完成"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["进入工作区"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testManualEnterpriseLoginAsksBeforeSendingCredentials() throws {
        guard let address = ProcessInfo.processInfo.environment["AT_IOS_MANUAL_TLS_ENTRY"] else {
            throw XCTSkip("Requires a fresh simulator and an AgentTeams HTTPS IP with a local CA.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-matrixAddress",address,"-controllerAddress",address]
        app.launch()
        let account = app.textFields["用户名或完整 Matrix ID"]
        XCTAssertTrue(account.waitForExistence(timeout:8))
        account.tap()
        account.typeText("qa")
        let password = app.secureTextFields["密码"]
        password.tap()
        password.typeText("qa")
        app.buttons["进入工作区"].tap()
        let prompt = app.alerts["信任此 AgentTeams 实例？"]
        XCTAssertTrue(prompt.waitForExistence(timeout:15))
        XCTAssertTrue(prompt.buttons["信任并登录"].exists)
        prompt.buttons["取消"].tap()
        XCTAssertTrue(account.waitForExistence(timeout:4))
    }

    private func voiceFixtureAddress() throws -> String {
        guard let address = ProcessInfo.processInfo.environment["AT_IOS_VOICE_NAVIGATION_FIXTURE"] else {
            throw XCTSkip("Run UITests/Fixtures/voice_navigation.py and set AT_IOS_VOICE_NAVIGATION_FIXTURE.")
        }
        return address
    }

    @MainActor
    private func launchVoiceNavigation(_ commands: [String], continuous: String? = nil, home: Bool = false) throws -> XCUIApplication {
        let address = try voiceFixtureAddress()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-matrixAddress",address,"-controllerAddress",address]
        app.launchEnvironment["AT_UI_CONTINUOUS_TRANSCRIPTS"] = continuous
        app.launchEnvironment["AT_UI_TEST_VOICE_TRANSCRIPTS"] = commands.joined(separator:"\n")
        app.launch()
        let voice = app.buttons["navigation.voice"]
        if !voice.waitForExistence(timeout:4) {
            let account = app.textFields["用户名或完整 Matrix ID"]
            XCTAssertTrue(account.waitForExistence(timeout:6))
            account.tap()
            account.typeText("qa")
            let password = app.secureTextFields["密码"]
            password.tap()
            password.typeText("qa")
            app.buttons["进入工作区"].tap()
        }

        if !home {
            XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
            app.buttons["助手"].tap()
        }
        return app
    }

    @MainActor
    func testComposerVoiceResumesOnlyAfterReturningToChat() throws {
        let app = try launchVoiceNavigation(["打开 Teami"],continuous:"填入：返回后继续")
        app.buttons["navigation.voice"].firstMatch.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        app.buttons["语音输入"].firstMatch.press(forDuration:0.85)
        let stop = app.buttons["停止持续语音"]
        XCTAssertTrue(stop.waitForExistence(timeout:3))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for:.runningBackground,timeout:2) || app.wait(for:.runningBackgroundSuspended,timeout:6))
        app.activate()
        XCTAssertTrue(stop.waitForExistence(timeout:5))
        wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "返回后继续"),object:input)],timeout:10)
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout:3))
    }

    @MainActor
    func testComposerVoiceStaysActiveAfterReleaseAndDraft() throws {
        let app = try launchVoiceNavigation(["打开 Teami"],continuous:"填入：调整第三页")
        app.buttons["navigation.voice"].firstMatch.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        app.buttons["语音输入"].firstMatch.press(forDuration:0.85)
        let stop = app.buttons["停止持续语音"]
        XCTAssertTrue(stop.waitForExistence(timeout:3))
        wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "调整第三页"),object:input)],timeout:10)
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout:3))
    }

    @MainActor
    func testVoiceFillOnlyAppendsToDraft() throws {
        let app = try launchVoiceNavigation(["打开 Teami", "填入：打开首页"],continuous:"填入：停止当前执行")
        let mic = app.buttons["navigation.voice"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout:8))
        mic.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        input.tap()
        input.typeText("Hello")
        mic.tap()
        wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Hello 打开首页"),object:input)],timeout:10)
        mic.press(forDuration:0.85)
        wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Hello 打开首页 停止当前执行"),object:input)],timeout:10)
        XCTAssertFalse(app.buttons["确认停止"].exists)
        XCTAssertFalse(app.buttons["navigation.voice.active"].exists)
    }

    @MainActor
    func testSpokenTaskAndBack() throws {
        let app = try launchVoiceNavigation(["帮我看看已完成的任务吧","返回上一页","跳到首页","帮我前往任务看板"])
        func say() {
            let mic = app.buttons["navigation.voice"].firstMatch
            XCTAssertTrue(mic.waitForExistence(timeout:8))
            mic.tap()
            let text = app.staticTexts["navigation.transcript"]
            XCTAssertTrue(text.waitForExistence(timeout:4))
            XCTAssertTrue(text.waitForNonExistence(timeout:8))
        }
        say()
        XCTAssertTrue(app.staticTexts["Release Task"].firstMatch.waitForExistence(timeout:8))
        say()
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:6))
        say()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout:6))
        say()
        XCTAssertTrue(app.buttons["board.search.open"].waitForExistence(timeout:6))
    }

    @MainActor
    func testVoiceHomeAndArchive() throws {
        let app = try launchVoiceNavigation(["打开 Teami", "跳到首页", "继续对话", "切换会话", "前往已归档会话"])
        func speak() {
            let voice = app.buttons["navigation.voice"]
            XCTAssertTrue(voice.waitForExistence(timeout:8))
            voice.tap()
            let transcript = app.staticTexts["navigation.transcript"]
            XCTAssertTrue(transcript.waitForExistence(timeout:4))
            XCTAssertTrue(transcript.waitForNonExistence(timeout:8))
        }
        speak()
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout:6))
        speak()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["首页"].isSelected)
        speak()
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout:6))
        speak()
        XCTAssertTrue(app.buttons["topic.primary"].waitForExistence(timeout:6))
        app.buttons["topic.primary"].tap()
        speak()
        XCTAssertTrue(app.navigationBars["已归档会话"].waitForExistence(timeout:6))
    }

    private func phase(_ name: String) async throws {
        let address = try voiceFixtureAddress()
        let url = try XCTUnwrap(URL(string:address + "/fixture/" + name))
        _ = try await URLSession.shared.data(from:url)
    }

    @MainActor
    func testGroupHistoryFoldsCoordinationText() async throws {
        let app = try launchVoiceNavigation(["查看 End Team 的消息已读状态"])
        app.buttons["navigation.voice"].tap()
        XCTAssertTrue(app.staticTexts["本周同步纪要"].waitForExistence(timeout:10))
        try await phase("group")
        let timeline = app.scrollViews["chat.timeline"]
        let expand = timeline.buttons["展开全文"]
        XCTAssertTrue(expand.waitForExistence(timeout:8))
        try await phase("reset")
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout:4))
        func checkShortHistory() {
            let gap = composer.frame.minY - expand.frame.maxY
            XCTAssertGreaterThanOrEqual(gap,0)
            XCTAssertLessThan(gap,100, "短会话应在输入框上方留出正常的消息间距")
        }
        checkShortHistory()
        capture("short-history")
        composer.tap()
        checkShortHistory()
        expand.tap()
        XCTAssertTrue(timeline.buttons["收起"].waitForExistence(timeout:4))
    }

    @MainActor
    func testOpeningHistoryFillsViewportThenReusesCache() async throws {
        try await phase("reset")
        try await phase("sparse")
        let address = try voiceFixtureAddress()
        func requests() async throws -> Int {
            let url = try XCTUnwrap(URL(string:address + "/fixture/pages"))
            let (data,_) = try await URLSession.shared.data(from:url)
            return try XCTUnwrap(JSONDecoder().decode([String:Int].self,from:data)["requests"])
        }
        var count = 0
        for attempt in 0...1 {
            let app = try launchVoiceNavigation([])
            let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "End Team助手")).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout:12))
            entry.tap()
            let timeline = app.scrollViews["chat.timeline"]
            XCTAssertTrue(timeline.waitForExistence(timeout:8))
            let latest = timeline.staticTexts["Short message 100"]
            XCTAssertTrue(latest.wait(for:\.isHittable,toEqual:true,timeout:8))
            // The floating header can leave a hidden pull label hittable.
            // Measure actual row coverage on the iPhone 17 fixture instead.
            let upper = timeline.staticTexts["Short message 92"]
            XCTAssertTrue(upper.wait(for:\.isHittable,toEqual:true,timeout:8))
            XCTAssertLessThan(upper.frame.midY,app.frame.height * 0.30)
            XCTAssertGreaterThan(latest.frame.midY,app.frame.height * 0.80)
            capture("history-fill-\(attempt)")
            let fetched = try await requests()
            if attempt == 0 {
                XCTAssertGreaterThan(fetched,0)
                XCTAssertLessThan(fetched,32)
                count = fetched
                try await Task.sleep(for:.seconds(1.5))
            } else {
                XCTAssertEqual(fetched,count)
            }
            app.terminate()
        }
        try await phase("reset")
    }

    @MainActor
    func testReadingHistoryDuringIncomingReplies() async throws {
        try await phase("reset")
        let app = try launchVoiceNavigation([])
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "End Team助手")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:12))
        entry.tap()
        let timeline = app.scrollViews["chat.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        try await phase("reading")
        let latest = app.buttons["新消息"]
        let process = timeline.buttons["chat.process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout:12))
        if latest.exists { latest.tap() }
        for _ in 0..<3 { timeline.swipeDown(velocity:.slow) }
        let labels = timeline.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Reading position '"))
        let middle = timeline.frame.midY
        let marker = try XCTUnwrap(labels.allElementsBoundByIndex.filter { $0.isHittable }.min {
            abs($0.frame.midY - middle) < abs($1.frame.midY - middle)
        })
        let name = marker.label
        let before = marker.frame.minY
        capture("reading-before")
        try await phase("growing")
        XCTAssertTrue(latest.waitForExistence(timeout:10))
        let pinned = timeline.staticTexts[name]
        XCTAssertEqual(pinned.frame.minY,before,accuracy:2)
        try await phase("incoming")
        XCTAssertTrue(timeline.staticTexts["Incoming reply 27"].waitForExistence(timeout:10))
        capture("reading-incoming")
        XCTAssertTrue(pinned.isHittable)
        XCTAssertEqual(pinned.frame.minY,before,accuracy:2)
        try await phase("finish")
        let end = timeline.staticTexts["回复已完整显示"]
        XCTAssertTrue(end.waitForExistence(timeout:10))
        XCTAssertEqual(pinned.frame.minY,before,accuracy:2)
        latest.tap()
        XCTAssertTrue(end.wait(for:\.isHittable,toEqual:true,timeout:6))
        try await phase("reset")
    }

    @MainActor
    func testCompletedAssistantFollowsTail() async throws {
        let app = try launchVoiceNavigation([])
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "End Team助手")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:12))
        entry.tap()
        let timeline = app.scrollViews["chat.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        try await phase("start")
        let latest = app.buttons["新消息"]
        if latest.waitForExistence(timeout:3) { latest.tap() }
        let process = timeline.buttons["chat.process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["切换会话"].exists)
        XCTAssertEqual(process.value as? String,"已展开")
        try await phase("finish")
        let end = timeline.staticTexts["回复已完整显示"]
        XCTAssertTrue(end.waitForExistence(timeout:10))
        XCTAssertTrue(end.wait(for:\.isHittable, toEqual:true, timeout:4))
        XCTAssertLessThanOrEqual(end.frame.maxY, app.textFields["chat.composer"].frame.minY)
        timeline.swipeDown()
        XCTAssertEqual(process.value as? String,"已折叠")
        process.tap()
        XCTAssertEqual(process.value as? String,"已展开")
        try await phase("followup")
        XCTAssertTrue(latest.waitForExistence(timeout:6))
        XCTAssertTrue(process.isHittable)
        XCTAssertEqual(process.value as? String,"已展开")
        try await phase("reset")
    }

    @MainActor
    func testTopicRenameDelete() throws {
        let app = try launchVoiceNavigation([])
        let create = app.buttons.matching(identifier:"新建对话").firstMatch
        XCTAssertTrue(create.waitForExistence(timeout:15))
        create.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        input.tap()
        input.typeText("Archive QA")
        app.buttons["发送"].tap()
        XCTAssertTrue(app.staticTexts["Archive QA"].waitForExistence(timeout:12))
        app.navigationBars.buttons.firstMatch.tap()
        let more = app.buttons["更多会话操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout:6))
        more.tap()
        app.buttons["重命名"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText(" Updated")
        app.alerts.buttons["保存"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS 'Updated'")).firstMatch.waitForExistence(timeout:6))
        more.tap()
        app.buttons["归档会话"].tap()
        let archive = app.buttons["topics.archive.all"]
        XCTAssertTrue(archive.waitForExistence(timeout:6))
        XCTAssertTrue(more.waitForNonExistence(timeout:6))
        XCTAssertFalse(app.buttons["已归档 (1)"].exists)
        archive.tap()
        let options = app.buttons["归档会话操作"]
        XCTAssertTrue(options.waitForExistence(timeout:6))
        options.tap()
        app.buttons["永久删除"].tap()
        app.alerts.buttons["取消"].tap()
        options.tap()
        app.buttons["永久删除"].tap()
        app.alerts.buttons["永久删除"].tap()
        XCTAssertTrue(app.staticTexts["暂无已归档会话"].waitForExistence(timeout:6))
    }

    @MainActor
    func testTopicArchiveRestore() throws {
        let app = try launchVoiceNavigation([])
        let create = app.buttons.matching(identifier:"新建对话").firstMatch
        XCTAssertTrue(create.waitForExistence(timeout:15))
        create.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        input.tap()
        input.typeText("Archive QA")
        app.buttons["发送"].tap()
        XCTAssertTrue(app.staticTexts["Archive QA"].waitForExistence(timeout:12))
        app.navigationBars.buttons.firstMatch.tap()
        let more = app.buttons["更多会话操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout:6))
        more.tap()
        app.buttons["归档会话"].tap()
        let archive = app.buttons["topics.archive.all"]
        XCTAssertTrue(archive.waitForExistence(timeout:6))
        XCTAssertTrue(more.waitForNonExistence(timeout:6))
        XCTAssertFalse(app.buttons["已归档 (1)"].exists)
        archive.tap()
        let restore = app.buttons["恢复会话"]
        XCTAssertTrue(restore.waitForExistence(timeout:5))
        app.buttons["完成"].tap()
        let main = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(main.waitForExistence(timeout:6))
        main.tap()
        let context = app.buttons["会话上下文"]
        XCTAssertTrue(context.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["切换会话"].exists)
        context.tap()
        let current = app.descendants(matching:.any)["topics.archive.current"].firstMatch
        XCTAssertTrue(current.waitForExistence(timeout:5),app.debugDescription)
        current.tap()
        XCTAssertTrue(restore.waitForExistence(timeout:5))
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout:6))
        XCTAssertTrue(app.staticTexts["暂无已归档会话"].waitForExistence(timeout:6))
    }

    @MainActor
    func testAssistantTopicSwitch() async throws {
        let app = try launchVoiceNavigation([])
        let create = app.buttons.matching(identifier:"新建对话").firstMatch
        XCTAssertTrue(create.waitForExistence(timeout:15))
        create.tap()
        let input = app.textFields["chat.composer"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        input.tap()
        input.typeText("Topic QA planning")
        app.buttons["发送"].tap()
        XCTAssertTrue(app.staticTexts["Topic QA planning"].waitForExistence(timeout:12))
        let toggle = app.buttons["切换会话"]
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        toggle.tap()
        try await phase("longMain")
        let main = app.buttons["topic.primary"]
        XCTAssertTrue(main.waitForExistence(timeout:5))
        main.tap()
        XCTAssertTrue(app.textFields["chat.composer"].waitForExistence(timeout:8))
        let mainEnd = app.staticTexts["主会话最后一条回复"]
        XCTAssertTrue(mainEnd.waitForExistence(timeout:8))
        XCTAssertTrue(mainEnd.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertLessThan(input.frame.minY - mainEnd.frame.maxY,100)
        XCTAssertLessThanOrEqual(mainEnd.frame.maxY,input.frame.minY)
        try await phase("topic")
        toggle.tap()
        let topic = app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Topic QA'")).firstMatch
        XCTAssertTrue(topic.waitForExistence(timeout:6))
        topic.tap()
        let card = app.staticTexts["请求已过期，请让 Manager 重新发起。"]
        XCTAssertTrue(card.waitForExistence(timeout:10))
        XCTAssertTrue(card.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertTrue(app.staticTexts["请使用上方的安全输入卡。"].waitForExistence(timeout:4))
        XCTAssertEqual(app.staticTexts.matching(identifier:"请求已过期，请让 Manager 重新发起。").count,1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '[secure_input:'")).firstMatch.exists)
        let heading = app.buttons["chat.heading"]
        XCTAssertEqual(heading.frame.midX,app.frame.midX,accuracy:5)
        input.tap()
        input.typeText("check")
        app.buttons["发送"].tap()
        try await phase("live")
        let timeline = app.scrollViews["chat.timeline"]
        let process = timeline.buttons["chat.process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout:10))
        XCTAssertTrue(process.wait(for:\.isHittable,toEqual:true,timeout:3))
        try await phase("tool")
        let tools = timeline.buttons.matching(NSPredicate(format:"identifier == 'chat.process' AND label CONTAINS '次工具'")).firstMatch
        XCTAssertTrue(tools.waitForExistence(timeout:6))
        XCTAssertTrue(tools.isHittable)
        XCTAssertTrue(timeline.scrollViews["chat.process.steps"].firstMatch.isHittable)
        try await phase("finishTopic")
        let end = timeline.staticTexts["回复已完整显示"]
        XCTAssertTrue(end.waitForExistence(timeout:10))
        XCTAssertTrue(end.wait(for:\.isHittable,toEqual:true,timeout:4))
        toggle.tap()
        main.tap()
        XCTAssertTrue(mainEnd.waitForExistence(timeout:8))
        toggle.tap()
        topic.tap()
        XCTAssertTrue(timeline.staticTexts["检查完成"].waitForExistence(timeout:8))
        let report = timeline.staticTexts["检查完成"]
        XCTAssertTrue(report.wait(for:\.isHittable,toEqual:true,timeout:4))
        let top = report.frame.maxY
        let buttonsBelow = timeline.buttons.matching(identifier:"展开全文").allElementsBoundByIndex
        let expand = try XCTUnwrap(buttonsBelow.first { $0.frame.midY > top && $0.isHittable })
        expand.tap()
        XCTAssertTrue(end.wait(for:\.isHittable,toEqual:true,timeout:5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["展开或收起会话"].waitForExistence(timeout:8))
        let buttons = app.buttons.matching(identifier:"新建对话")
        XCTAssertTrue(buttons.element(boundBy:1).waitForExistence(timeout:6))
        XCTAssertEqual(buttons.element(boundBy:0).frame.midX,buttons.element(boundBy:1).frame.midX,accuracy:1)
        try await phase("reset")
    }

    @MainActor
    func testArchivedActiveTaskCannotBeDeleted() async throws {
        let app = try launchVoiceNavigation([],home:true)
        try await phase("archivedActive")
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Proof'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '暂不能永久删除'")).firstMatch.waitForExistence(timeout:8))
        app.buttons["更多任务操作"].tap()
        XCTAssertTrue(app.buttons["恢复"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["永久删除"].exists)
        try await phase("reset")
    }

    @MainActor
    func testHomeNavigation() throws {
        let app = try launchVoiceNavigation([],home:true)
        let home = app.buttons["首页"]
        XCTAssertTrue(home.waitForExistence(timeout:15))
        XCTAssertTrue(home.isSelected)
        XCTAssertTrue(app.staticTexts["助手主动消息"].waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts["任务动态"].waitForExistence(timeout:10))
        capture("home")
        for name in ["助手","工作台","团队","首页"] {
            app.buttons[name].tap()
            XCTAssertTrue(app.buttons[name].isSelected)
        }
        XCTAssertTrue(app.buttons["navigation.voice"].exists)
        app.buttons["home.resume"].tap()
        XCTAssertTrue(app.buttons["chat.heading"].waitForExistence(timeout:8))
    }

    @MainActor
    func testAccountAvatar() throws {
        let app = try launchVoiceNavigation([])
        let account = app.buttons["账号与连接"]
        XCTAssertTrue(account.waitForExistence(timeout:10))
        account.tap()
        let row = app.buttons["account.avatar"]
        XCTAssertTrue(row.waitForExistence(timeout:5))
        row.tap()
        let password = app.secureTextFields.matching(identifier:"当前账号密码").firstMatch
        if password.waitForExistence(timeout:3) && password.isHittable {
            password.tap()
            password.typeText("qa")
            app.buttons["连接"].firstMatch.tap()
        }
        let tile = app.buttons["avatar.preset.local-example"]
        XCTAssertTrue(tile.waitForExistence(timeout:8))
        tile.tap()
        capture("avatar-selection")
        app.buttons["保存头像"].tap()
        let updated = app.buttons.matching(NSPredicate(format:"identifier == 'account.avatar' AND label CONTAINS '头像已更新'")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout:8))
    }

    @MainActor
    func testAssistantBellOpensSharedInboxAndReminder() throws {
        let app = try launchVoiceNavigation([])
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        let bell = app.buttons["inbox.bell"].firstMatch
        XCTAssertTrue(bell.wait(for:\.label,toEqual:"待处理与提醒，1 条",timeout:5))
        XCTAssertLessThan(bell.frame.midX,app.buttons["账号与连接"].frame.midX)
        XCTAssertLessThan(bell.frame.maxY,app.staticTexts["AgentTeams 平台助手"].frame.minY)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label BEGINSWITH '待处理与提醒 · ' OR label CONTAINS '待处理 1'")).firstMatch.exists)
        capture("assistantBell")
        bell.tap()
        let reminder = app.buttons["inbox.reminder/$qa-welcome"]
        XCTAssertTrue(reminder.waitForExistence(timeout:5))
        capture("assistantInbox")
        app.buttons["关闭"].tap()
        app.buttons["团队"].tap()
        XCTAssertEqual(bell.label,"待处理与提醒，1 条")
        app.buttons["工作台"].tap()
        XCTAssertTrue(app.buttons["board.search.open"].waitForExistence(timeout:5))
        XCTAssertEqual(bell.label,"待处理与提醒，1 条")
        app.buttons["助手"].tap()
        bell.tap()
        XCTAssertTrue(reminder.waitForExistence(timeout:5))
        reminder.tap()
        XCTAssertTrue(app.buttons["chat.heading"].waitForExistence(timeout:8))
    }

    @MainActor
    func testDockKeepsContinuousVoiceAcrossBoardCollapseAndDetail() throws {
        let app = try launchVoiceNavigation([], continuous:"")
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        let toggle = app.buttons["navigation.tools"]
        let mic = app.buttons["navigation.voice"]
        if !mic.exists { toggle.tap() }
        app.buttons["工作台"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout:5))
        XCTAssertEqual(app.buttons.matching(identifier:"navigation.voice").count,1)
        XCTAssertGreaterThan(mic.frame.minY,app.buttons["board.view"].frame.maxY)
        mic.press(forDuration:0.8)
        let active = app.buttons["navigation.voice.active"]
        XCTAssertTrue(active.waitForExistence(timeout:4))
        toggle.tap()
        XCTAssertTrue(active.waitForNonExistence(timeout:3))
        capture("voiceDockFolded")
        app.buttons["团队"].tap()
        XCTAssertFalse(active.exists)
        toggle.tap()
        XCTAssertTrue(active.waitForExistence(timeout:3))
        app.buttons["工作台"].tap()
        capture("voiceDockBoard")
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Audit'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout:5))
        card.tap()
        XCTAssertTrue(app.buttons["拓扑"].waitForExistence(timeout:5))
        XCTAssertTrue(toggle.exists)
        active.tap()
        let pause = app.buttons["暂停监听"]
        XCTAssertTrue(pause.waitForExistence(timeout:4))
        pause.tap()
        XCTAssertTrue(app.buttons["继续监听"].waitForExistence(timeout:4))
        app.buttons["结束持续语音"].tap()
        XCTAssertTrue(mic.waitForExistence(timeout:4))
    }

    @MainActor
    func testBoardLongPressShortcuts() throws {
        let app = try launchVoiceNavigation([])
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        app.buttons["工作台"].tap()
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Proof'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout:6))
        card.press(forDuration:0.7)
        let archive = app.buttons["board.action.归档"]
        XCTAssertTrue(archive.waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["board.action.删除"].exists)
        XCTAssertFalse(app.buttons["拓扑"].exists)
        capture("taskActions")
        archive.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:4))
        app.alerts.buttons["返回"].tap()
        if !app.buttons["board.action.取消"].exists { card.press(forDuration:0.7) }
        app.buttons["board.action.取消"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout:4))
        XCTAssertFalse(app.alerts.buttons["确认取消"].isEnabled)
        app.alerts.buttons["返回"].tap()
        if !app.buttons["board.action.协作"].exists { card.press(forDuration:0.7) }
        app.buttons["board.action.协作"].tap()
        XCTAssertTrue(app.staticTexts["chat.heading"].waitForExistence(timeout:6))
    }

    @MainActor
    func testBoardScrollsWithinCompletedGroupByDefault() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_BOARD_ROWS"] == "1")
        let app = try launchVoiceNavigation([])
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        app.buttons["工作台"].tap()
        let total = app.staticTexts["19"]
        XCTAssertTrue(total.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label CONTAINS '查看更多' OR label CONTAINS '收起' AND identifier BEGINSWITH 'board.'")).firstMatch.exists)
        let grid = app.scrollViews["board.scroll.已完成"]
        XCTAssertTrue(grid.waitForExistence(timeout:5))
        capture("boardGroupBefore")
        let headerY = total.frame.minY
        let first = grid.buttons.firstMatch
        let firstLabel = first.label
        let y = first.frame.midY
        let start = grid.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.66))
        start.press(forDuration:0.06,thenDragTo:start.withOffset(CGVector(dx:0,dy:-150)),
                    withVelocity:.slow,thenHoldForDuration:0.4)
        capture("boardGroupScroll")
        XCTAssertEqual(headerY,total.frame.minY,accuracy:3)
        XCTAssertTrue(first.label != firstLabel || first.frame.midY < y - 60)
        grid.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertTrue(app.buttons["拓扑"].waitForExistence(timeout:5))
    }

    @MainActor
    func testTaskTopologyPansAndResetsWithoutOpeningNode() async throws {
        try await phase("largeGraph")
        addTeardownBlock { [self] in try await phase("reset") }
        let app = try launchVoiceNavigation([])
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Release Task")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout:6))
        card.tap()
        app.buttons["拓扑"].tap()
        let graph = app.scrollViews["task.topology"]
        XCTAssertTrue(graph.waitForExistence(timeout:6))
        let node = graph.buttons.firstMatch
        XCTAssertTrue(node.waitForExistence(timeout:5))
        let initial = node.frame
        let start = graph.coordinate(withNormalizedOffset:CGVector(dx:0.84,dy:0.84))
        start.press(forDuration:0.08,thenDragTo:start.withOffset(CGVector(dx:-62,dy:-58)),
                    withVelocity:.slow,thenHoldForDuration:0.3)
        XCTAssertLessThan(node.frame.midX,initial.midX - 15)
        XCTAssertLessThan(node.frame.midY,initial.midY - 15)
        XCTAssertFalse(app.staticTexts["节点详情"].exists)
        app.buttons["适配拓扑"].tap()
        XCTAssertEqual(node.frame.midX,initial.midX,accuracy:3)
        XCTAssertEqual(node.frame.midY,initial.midY,accuracy:3)
        node.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:5))
    }

    @MainActor
    func testBoardCardOpensDetailAndReturnsToSearch() throws {
        let app = try launchVoiceNavigation([])
        let work = app.buttons["工作台"]
        XCTAssertTrue(work.waitForExistence(timeout:12))
        work.tap()
        app.buttons["board.search.open"].tap()
        let search = app.textFields["board.search"]
        XCTAssertTrue(search.waitForExistence(timeout:5))
        search.tap()
        search.typeText("Release")
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Release Task")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout:5))
        card.tap()
        XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout:5))
        let node = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "回归测试")).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout:6))
        node.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:5))
        app.buttons["完成"].firstMatch.tap()
        edgeBack(app)
        XCTAssertTrue(card.waitForExistence(timeout:5))
        XCTAssertEqual(search.value as? String,"Release")
        app.buttons["取消"].firstMatch.tap()
        let blocked = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Audit")).firstMatch
        XCTAssertTrue(blocked.waitForExistence(timeout:5))
        blocked.tap()
        let step = app.buttons["task.currentStep"]
        XCTAssertTrue(step.waitForExistence(timeout:5))
        XCTAssertTrue(step.label.contains("核对输入"))
        step.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:5))
    }

    @MainActor
    func testTaskLoadingKeepsContentPosition() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_TASK_LOADING_TEST"] == "1",
                          "Run the voice fixture and test with AT_IOS_TASK_LOADING_TEST=1.")
        let app = try launchVoiceNavigation([])
        app.buttons["工作台"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Audit")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        let step = app.buttons["task.currentStep"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        let title = app.staticTexts["Audit"].firstMatch
        let spinner = app.activityIndicators["正在加载"]
        XCTAssertTrue(spinner.waitForExistence(timeout: 2))
        let top = title.frame.minY
        let row = step.frame.minY
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 8))
        XCTAssertEqual(title.frame.minY, top, accuracy: 1)
        XCTAssertEqual(step.frame.minY, row, accuracy: 1)
    }

    @MainActor
    func testPreparingTaskKeepsDetailOpen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_PREPARING_TASK"] == "1",
                          "Launch a fresh voice_navigation.py with AT_IOS_PREPARING_TASK=1.")
        let app = try launchVoiceNavigation([])
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:12))
        entry.tap()
        XCTAssertTrue(app.buttons["chat.tasks"].waitForExistence(timeout:8))
        app.buttons["chat.tasks"].tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Release Task'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:6))
        task.tap()
        let button = app.buttons["进入任务房间"]
        XCTAssertTrue(button.waitForExistence(timeout:6))
        button.tap()
        let waiting = app.staticTexts["协作房间尚未创建，请稍后重试"]
        XCTAssertTrue(waiting.waitForExistence(timeout:3))
        capture("collaboration-wait")
        XCTAssertTrue(app.staticTexts["任务详情"].exists)
        XCTAssertTrue(app.buttons["进入来源会话"].exists)
        XCTAssertTrue(waiting.waitForNonExistence(timeout:6))
        button.tap()
        XCTAssertTrue(app.staticTexts["任务详情"].waitForNonExistence(timeout:5))
        capture("collaboration-ready")
    }

    @MainActor
    func testConversationTaskFilters() throws {
        let app = try launchVoiceNavigation([])
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:12))
        entry.tap()
        XCTAssertTrue(app.buttons["chat.tasks"].waitForExistence(timeout:8))
        app.buttons["chat.files"].tap()
        let file = app.buttons["chat.file"]
        XCTAssertTrue(file.waitForExistence(timeout:6))
        XCTAssertTrue(file.label.contains("proof.md"))
        app.buttons["完成"].tap()
        app.buttons["chat.tasks"].tap()
        let review = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Proof'")).firstMatch
        let done = app.buttons.matching(NSPredicate(format:"label CONTAINS 'Release Task'")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:6))
        XCTAssertTrue(done.exists)
        app.segmentedControls.buttons["待验收"].tap()
        XCTAssertTrue(review.label.contains("待验收"))
        XCTAssertFalse(done.exists)
        capture("review-shelf")
        app.segmentedControls.buttons["已完成"].tap()
        XCTAssertTrue(done.exists)
        XCTAssertFalse(review.exists)
        done.tap()
        XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout:6))
    }

    @MainActor
    func testAssistantIdentityOnlineAndSleeping() async throws {
        // The working animation follows activity in this room, not global status.
        try await phase("workingAssistant")
        addTeardownBlock { [self] in try await phase("reset") }
        let app = try launchVoiceNavigation([])
        for (name, role, online) in [("Teami","AgentTeams 平台助手",true),("End Team助手","团队助手 · end-team",false)] {
            let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout:12))
            entry.tap()
            let heading = app.buttons["chat.heading"]
            XCTAssertTrue(heading.waitForExistence(timeout:8))
            XCTAssertEqual(heading.label,name + "、" + role)
            XCTAssertFalse(app.buttons["chat.squads.menu"].exists)
            XCTAssertFalse(app.buttons["提醒设置"].exists)
            // Compare the portrait itself, excluding the translucent name and moving chat behind it.
            func portrait() throws -> Data {
                let image = heading.screenshot().image
                let scale = image.scale
                let rect = CGRect(x:(image.size.width / 2 - 12) * scale,y:8 * scale,width:24 * scale,height:24 * scale)
                let crop = try XCTUnwrap(image.cgImage?.cropping(to:rect))
                return try XCTUnwrap(UIImage(cgImage:crop).pngData())
            }
            try await Task.sleep(for: .seconds(1))
            let before = try portrait()
            try await Task.sleep(for: .milliseconds(1200))
            let after = try portrait()
            XCTAssertEqual(before != after, online && !UIAccessibility.isReduceMotionEnabled)
            heading.tap()
            XCTAssertTrue(app.staticTexts[online ? role : role + " · 助手休眠中"].waitForExistence(timeout:4))
            XCTAssertTrue(app.buttons["提醒设置"].exists)
            if online {
                XCTAssertFalse(app.buttons["chat.squads.menu"].exists)
                app.terminate()
                app.launch()
            } else {
                XCTAssertFalse(app.buttons["chat.squads.menu"].exists)
            }
        }
    }

    @MainActor
    func testVoiceNavigationFromTaskThroughArtifactsToAssistant() throws {
        let commands = ["打开发布任务", "查看这个任务的产物", "打开 End Team 助手"]
        let app = try launchVoiceNavigation([commands[0]] + commands)
        let voice = app.buttons["navigation.voice"]
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "End Team助手")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:8))
        entry.tap()
        let taskButton = app.buttons["chat.tasks"]
        let assistant = app.buttons["chat.heading"]
        XCTAssertTrue(taskButton.waitForExistence(timeout:8))
        XCTAssertEqual(voice.frame.midX,taskButton.frame.midX,accuracy:2)
        XCTAssertEqual(taskButton.frame.midY - voice.frame.midY,44,accuracy:2)
        capture("voice-navigation-dock")

        let bubble = app.staticTexts["navigation.status"]
        func start(_ command: String) {
            XCTAssertTrue(voice.waitForExistence(timeout:10))
            voice.tap()
            XCTAssertTrue(bubble.waitForExistence(timeout:3))
            XCTAssertEqual(bubble.label,"正在听…")
            XCTAssertEqual(app.staticTexts["navigation.transcript"].label,command)
        }

        start(commands[0])
        capture("voice-navigation-bubble")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.13,dy:0.28)).tap()
        XCTAssertTrue(bubble.waitForNonExistence(timeout:3))
        XCTAssertTrue(assistant.exists)

        start(commands[0])
        XCTAssertTrue(bubble.waitForNonExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["Release Task"].waitForExistence(timeout:5))
        start(commands[1])
        XCTAssertTrue(bubble.waitForNonExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["产物"].waitForExistence(timeout:5))
        let location = app.buttons["artifacts.location"]
        XCTAssertTrue(location.waitForExistence(timeout:5))
        XCTAssertEqual(location.label,"end-team / Release Task")
        for filename in ["release-notes.md", "verification-report.pdf"] {
            let file = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",filename)).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout:5),filename)
        }
        start(commands[2])
        XCTAssertTrue(bubble.waitForNonExistence(timeout:8))
        XCTAssertTrue(assistant.waitForExistence(timeout:5))
        XCTAssertTrue(assistant.label.contains("End Team"))
        XCTAssertTrue(app.staticTexts["Voice navigation test room"].waitForExistence(timeout:5))
        capture("voice-navigation-assistant")
    }

    @MainActor
    func testVoiceNavigationMainDestinations() throws {
        let commands = ["打开 Teami", "打开任务首页", "导航到发布任务", "打开我的产物"]
        let app = try launchVoiceNavigation(commands)
        let voice = app.buttons["navigation.voice"]
        let status = app.staticTexts["navigation.status"]

        func run(_ command: String) {
            XCTAssertTrue(voice.waitForExistence(timeout:8))
            voice.tap()
            XCTAssertTrue(status.waitForExistence(timeout:3))
            XCTAssertEqual(app.staticTexts["navigation.transcript"].label,command)
            XCTAssertTrue(status.waitForNonExistence(timeout:8))
        }

        run(commands[0])
        XCTAssertTrue(app.staticTexts["你好，我是 Teami。"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout:5))
        capture("voice-navigation-platform-assistant")
        run(commands[1])
        XCTAssertTrue(app.buttons["board.search.open"].waitForExistence(timeout:5))
        capture("voice-navigation-task-home")
        run(commands[2])
        XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["Release Task"].exists)
        capture("voice-navigation-task-detail")
        run(commands[3])
        XCTAssertTrue(app.staticTexts["产物"].waitForExistence(timeout:5))
        let artifacts = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "独立任务")).firstMatch
        XCTAssertTrue(artifacts.waitForExistence(timeout:5))
        capture("voice-navigation-my-artifacts")
    }

    @MainActor
    func testVoiceNavigationKeepsCurrentRoomForUnknownControllerAction() throws {
        let app = try launchVoiceNavigation(["打开我的收藏"])
        let entry = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:8))
        entry.tap()

        let heading = app.buttons["chat.heading"]
        XCTAssertTrue(heading.waitForExistence(timeout:5))
        let title = heading.label
        app.buttons["navigation.voice"].tap()
        let status = app.staticTexts["navigation.status"]
        XCTAssertTrue(status.wait(for:\.label,toEqual:"当前版本暂不支持该项能力",timeout:8))
        XCTAssertTrue(status.waitForNonExistence(timeout:6))
        XCTAssertEqual(heading.label,title)
    }

    @MainActor
    func testVoiceNavigationTeamFilesAndSubtask() throws {
        let app = try launchVoiceNavigation(["打开 End Team 文件区","打开发布任务下的回归测试"])
        let voice = app.buttons["navigation.voice"]
        voice.tap()
        let file = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "team-checklist.md")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout:10))
        voice.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["子任务概要"].exists)
    }

    @MainActor
    func testVoiceNavigationFilePreview() throws {
        let app = try launchVoiceNavigation(["预览 release-notes.md"])
        app.buttons["navigation.voice"].tap()
        XCTAssertTrue(app.staticTexts["release-notes.md"].waitForExistence(timeout:10))
        let body = app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "Voice preview fixture"))
        XCTAssertTrue(body.firstMatch.waitForExistence(timeout:6))
    }

    @MainActor
    func testVoiceNavigationReadStatusFallsBackToRoom() throws {
        let app = try launchVoiceNavigation(["查看 End Team 的消息已读状态"])
        app.buttons["navigation.voice"].tap()
        XCTAssertTrue(app.staticTexts["chat.heading"].waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["本周同步纪要"].waitForExistence(timeout:5))
    }

    @MainActor
    func testVoiceNavigationFiltersAndFindsRooms() throws {
        let commands = ["哪些任务卡住了", "打开 Audit 任务的协作会话", "查看待验收任务",
                        "在 End Team 里搜同步", "有哪些问题等我回答", "查看未读消息", "打开 Audit 任务的来源消息"]
        let app = try launchVoiceNavigation(commands)
        func run() {
            let voice = app.buttons["navigation.voice"]
            XCTAssertTrue(voice.waitForExistence(timeout:8))
            voice.tap()
            let status = app.staticTexts["navigation.status"]
            XCTAssertTrue(status.waitForExistence(timeout:4))
            XCTAssertTrue(status.waitForNonExistence(timeout:8))
        }
        run()
        XCTAssertTrue(app.buttons["清除筛选"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Audit")).firstMatch.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Release Task")).firstMatch.exists)
        run()
        XCTAssertTrue(app.staticTexts["chat.heading"].waitForExistence(timeout:5))
        run()
        XCTAssertTrue(app.staticTexts["待验收"].waitForExistence(timeout:5))
        run()
        XCTAssertTrue(app.textFields["搜索本会话消息"].waitForExistence(timeout:5))
        XCTAssertEqual(app.textFields["搜索本会话消息"].value as? String,"同步")
        run()
        XCTAssertTrue(app.staticTexts["待回答"].waitForExistence(timeout:5))
        run()
        XCTAssertTrue(app.staticTexts["未读会话"].waitForExistence(timeout:5))
        run()
        XCTAssertTrue(app.staticTexts["你好，我是 Teami。"].waitForExistence(timeout:5))
    }

    @MainActor
    func testVoiceNavigationOpensNestedPagesAndPopulatesSearch() throws {
        let commands = ["打开我的团队", "打开 End Team 团队", "打开 End Team 群聊", "搜会话同步",
                        "搜索任务 Release", "看 Release Task 的拓扑", "搜索我的文件 release", "打开我的待办"]
        let app = try launchVoiceNavigation(commands)
        let voice = app.buttons["navigation.voice"]
        let status = app.staticTexts["navigation.status"]

        func run(_ index: Int) {
            XCTAssertTrue(voice.waitForExistence(timeout:8))
            voice.tap()
            XCTAssertTrue(app.staticTexts["navigation.transcript"].wait(for:\.label,toEqual:commands[index],timeout:3))
            XCTAssertTrue(status.waitForNonExistence(timeout:8))
        }

        func expectSearch(_ id: String, value: String) {
            let field = app.textFields[id]
            let expectation = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",value), object:field)
            XCTAssertEqual(XCTWaiter.wait(for:[expectation],timeout:5),.completed)
        }

        run(0)
        let team = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "End Team")).firstMatch
        XCTAssertTrue(team.waitForExistence(timeout:5))
        run(1)
        XCTAssertTrue(app.staticTexts["团队群聊"].waitForExistence(timeout:5))
        run(2)
        XCTAssertTrue(app.staticTexts["chat.heading"].waitForExistence(timeout:5))
        run(3)
        expectSearch("搜索本会话消息",value:"同步")
        XCTAssertTrue(app.scrollViews["search.results"].waitForExistence(timeout:5))
        run(4)
        expectSearch("board.search",value:"Release")
        run(5)
        XCTAssertTrue(app.buttons["拓扑"].wait(for:\.isSelected,toEqual:true,timeout:5))
        run(6)
        expectSearch("搜索文件名或路径",value:"release")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "release-notes.md")).firstMatch.waitForExistence(timeout:5))
        run(7)
        XCTAssertTrue(app.staticTexts["待处理与提醒"].waitForExistence(timeout:5))
    }

    @MainActor
    func testManagerSecureInputFixture() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["AT_NATIVE_SECURE_FIXTURE"] == "http://127.0.0.1:19743",
                          "Requires the isolated loopback fixture.")
        let address = "http://127.0.0.1:19743"
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-controllerAddress",address]
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        let account = app.textFields["用户名或完整 Matrix ID"]
        if account.waitForExistence(timeout:3) {
            let password = app.secureTextFields["密码"]
            for field in [account,password] {
                for _ in 0..<5 where !field.isHittable { app.swipeUp(velocity:.slow) }
                XCTAssertTrue(field.isHittable)
                field.tap()
                field.typeText("fixture\n")
            }
            let login = app.buttons["进入工作区"]
            for _ in 0..<5 where !login.isHittable && !assistant.exists { app.swipeUp(velocity:.slow) }
            if !assistant.exists { login.tap() }
        }
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:20))
        assistant.tap()
        let menu = app.buttons["chat.squads.menu"]
        let identity = app.buttons["chat.heading"]
        XCTAssertTrue(identity.waitForExistence(timeout:10))
        XCTAssertFalse(menu.exists)
        identity.tap()
        XCTAssertTrue(app.buttons["提醒设置"].waitForExistence(timeout:5))
        XCTAssertFalse(menu.exists)
        XCTAssertFalse(app.buttons["部署开发小队"].exists)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:0.55)).tap()

        let secure = app.secureTextFields["API Key"]
        XCTAssertTrue(secure.waitForExistence(timeout:15))
        let purpose = app.staticTexts["将凭证保存到此部署的模型连接。"]
        let privacy = app.staticTexts["凭证加密提交，不会发到聊天，也不会作为模型输入。"]
        XCTAssertTrue(purpose.exists)
        XCTAssertTrue(privacy.exists)
        XCTAssertLessThan(purpose.frame.maxY,secure.frame.minY)
        XCTAssertGreaterThan(privacy.frame.minY,secure.frame.maxY)
        XCTAssertFalse(app.staticTexts["https://api.openai.com/v1"].exists)
        XCTAssertTrue(app.staticTexts["准备好了，请核对连接后输入凭证。"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "[secure_input:")).firstMatch.exists)
        capture("secure-input-ios-pending")
        app.buttons["连接详情"].tap()
        XCTAssertTrue(app.staticTexts["https://api.openai.com/v1"].exists)
        XCTAssertTrue(purpose.exists)
        app.buttons["收起连接详情"].tap()
        secure.tap()
        secure.typeText("native-qa-fixture-only")
        let submit = app.buttons["保存连接"]
        for _ in 0..<3 where !submit.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(submit.isHittable)
        submit.tap()
        XCTAssertTrue(app.staticTexts["已保存，待验证"].waitForExistence(timeout:15))
        XCTAssertTrue(secure.waitForNonExistence(timeout:5))
        capture("secure-input-ios-saved")
    }

    @MainActor
    func testLoginConnectionError() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LOGIN_UI"] == "1", "Requires a signed-out simulator with loopback port 1 closed.")
        continueAfterFailure = false
        let app = XCUIApplication()
        let address = "http://127.0.0.1:1"
        app.launchArguments = ["-matrixAddress",address,"-controllerAddress",address]
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        let workspace = app.textFields["地址"]
        XCTAssertTrue(workspace.waitForExistence(timeout:6))
        XCTAssertEqual(workspace.value as? String,address)
        app.buttons["地址说明"].tap()
        let help = app.alerts["地址说明"]
        XCTAssertTrue(help.waitForExistence(timeout:3))
        help.buttons["知道了"].tap()
        XCTAssertFalse(app.textFields["Matrix 地址"].exists)
        XCTAssertFalse(app.buttons["单独配置 Matrix"].exists)
        let warning = app.staticTexts["HTTP 连接未加密，建议仅在可信局域网内使用。其他网络请使用 HTTPS。"]
        XCTAssertTrue(warning.exists)
        let account = app.textFields["用户名或完整 Matrix ID"]
        let password = app.secureTextFields["密码"]
        let login = app.buttons["进入工作区"]
        XCTAssertFalse(login.isEnabled)
        for field in [account,password,login] {
            for _ in 0..<6 where !field.isHittable { app.scrollViews.firstMatch.swipeUp(velocity:.slow) }
            XCTAssertTrue(field.isHittable)
            if field == password { XCTAssertGreaterThan(password.frame.midY - account.frame.midY, 72) }
            if field == login { XCTAssertTrue(login.isEnabled) }
            field.tap()
            if field.elementType != .button { field.typeText(field == password ? "test\n" : "test") }
        }
        let error = app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "端口")).firstMatch
        let visible = error.wait(for:\.isHittable,toEqual:true,timeout:6)
        let tagline = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "随时随地")).firstMatch
        XCTAssertTrue(tagline.exists)
        XCTAssertGreaterThanOrEqual(tagline.frame.minY, login.frame.maxY)
        capture("connection")
        XCTAssertTrue(visible)
        XCTAssertTrue(workspace.isHittable)
        XCTAssertEqual(account.value as? String,"test")
        workspace.tap()
        workspace.typeText("8")
        XCTAssertTrue(error.waitForNonExistence(timeout:4))
        capture("correcting")
    }
    #endif

    @MainActor
    func testChatAccessibility() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_CHAT_AX"] == "1",
                          "Requires a signed-in simulator with recent platform assistant messages. Opening marks them read.")
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        assistant.tap()
        XCTAssertTrue(app.buttons["会话上下文"].waitForExistence(timeout:10))
        let timeline = app.scrollViews.firstMatch
        let markers = timeline.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.'"))
        XCTAssertTrue(markers.firstMatch.waitForExistence(timeout:10))
        capture("chatAX")
        timeline.swipeDown()
        capture("chatMeta")
        try app.performAccessibilityAudit(for:[.hitRegion,.sufficientElementDescription,.trait,.textClipped])
        XCTAssertEqual(app.buttons["chat.heading"].label,"Teami、AgentTeams 平台助手")
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(composer.exists)
        XCTAssertEqual(composer.label,"输入消息")
        let fields = markers.firstMatch.label.components(separatedBy:"、")
        XCTAssertGreaterThanOrEqual(fields.count,2)
        XCTAssertFalse(fields[0].isEmpty)
        XCTAssertTrue(fields[1].contains(where:\.isNumber))
        let accessibilitySize = env["AT_IOS_AX_SIZE"]?.localizedCaseInsensitiveContains("accessibility") == true
        XCTAssertFalse(app.buttons["提及成员"].exists)
        for name in ["添加附件","语音输入"] {
            let button = app.buttons[name]
            let minimumWidth: CGFloat = name == "语音输入"
                ? (accessibilitySize ? 44 : 36)
                : (accessibilitySize ? 36 : 30)
            XCTAssertGreaterThanOrEqual(button.frame.width + 0.01, minimumWidth)
            XCTAssertGreaterThanOrEqual(button.frame.height,43.99)
        }
        if env["AT_IOS_OWN_MESSAGE_MENU"] == "1" {
            let own = markers.matching(NSPredicate(format:"label BEGINSWITH '你、'")).firstMatch
            for _ in 0..<5 where !own.exists || !own.isHittable { timeline.swipeDown() }
            XCTAssertTrue(own.isHittable)
            XCTAssertTrue(own.label.hasSuffix("、已读") || own.label.hasSuffix("、已发送") ||
                          own.label.hasSuffix("、未读") || own.label.hasSuffix("、已加入当前执行") || own.label.contains(" · 未读 "))
            capture("ownHeader")
            own.press(forDuration:0.8)
            XCTAssertTrue(app.buttons["引用回复"].waitForExistence(timeout:4))
            XCTAssertTrue(app.buttons["打开话题"].exists)
            XCTAssertTrue(app.buttons["撤回"].exists)
            capture("ownActions")
            let retract = app.buttons["撤回"]
            if !retract.isHittable {
                app.buttons["打开话题"].swipeUp()
                XCTAssertTrue(retract.wait(for:\.isHittable,toEqual:true,timeout:4))
                capture("moreActions")
            }
        } else {
            tapComposer(app,offset:-21)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5))
            composer.typeText("Hi\nDraft")
            XCTAssertEqual(composer.value as? String,"Hi\nDraft")
            capture("chatEdit")
        }
    }

    @MainActor
    func testAssistantRoleScope() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_SCOPE_ROLE"] != nil,
                          "Requires a signed-in platform admin or ordinary member with a joined team.")
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let role = try XCTUnwrap(env["AT_IOS_SCOPE_ROLE"])
        continueAfterFailure = false
        XCTAssertTrue(["platform","member"].contains(role))
        let app = XCUIApplication()
        app.launch()
        let issue = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "部分数据暂不可用")).firstMatch
        XCTAssertTrue(app.buttons["团队"].waitForExistence(timeout:15))
        app.buttons["团队"].tap()
        let row = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", team)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:12))
        capture("roleTeams")
        app.buttons["工作台"].tap()
        XCTAssertTrue(app.buttons["board.view"].waitForExistence(timeout:10))
        XCTAssertFalse(issue.exists)
        capture("roleBoard")
        app.buttons["助手"].tap()
        let heading = role == "platform" ? "AgentTeams 平台助手" : "暂无可访问的助手"
        XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout:10))
        XCTAssertEqual(app.staticTexts["AgentTeams 平台助手"].exists,role == "platform")
        if role == "member" { XCTAssertFalse(app.staticTexts["团队助手"].exists) }
        XCTAssertFalse(issue.exists)
        capture("roleAssistants")
    }

    @MainActor
    func testBottomNavigationHitTargets() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_LIVE_UI"] == "1",
                          "Requires an already signed-in simulator.")
        let app = XCUIApplication()
        app.launch()
        let tabs = ["首页","助手","工作台","团队"].map { app.buttons[$0] }
        XCTAssertTrue(tabs[0].waitForExistence(timeout:12))
        let frames = tabs.map(\.frame)
        for index in tabs.indices {
            let frame = frames[index]
            XCTAssertEqual(frame.width,frames[0].width,accuracy:1)
            XCTAssertEqual(frame.midY,frames[0].midY,accuracy:1)
            XCTAssertGreaterThanOrEqual(frame.height,44)
            XCTAssertGreaterThanOrEqual(frame.width,44)
            if index > 0 { XCTAssertGreaterThanOrEqual(frame.minX,frames[index-1].maxX) }
            tabs[index].coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.5)).tap()
            XCTAssertTrue(tabs[index].isSelected)
            capture("bottom-tab-\(index)")
        }
        tabs[0].tap()
    }

    @MainActor
    func testNavigationAccessibility() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TEAM"] != nil,
                          "Requires a signed-in account with a joined team.")
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        func audit(_ name: String) throws {
            capture(name)
            try app.performAccessibilityAudit(for:[.hitRegion,.sufficientElementDescription,.trait])
        }
        func tapLowerEdge(_ element: XCUIElement) {
            element.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
                .withOffset(CGVector(dx:0,dy:20)).tap()
        }
        func checkSearch(_ field: XCUIElement) {
            tapLowerEdge(field)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:4))
            XCTAssertTrue(field.isHittable)
            XCTAssertLessThanOrEqual(field.frame.maxY,app.keyboards.firstMatch.frame.minY)
            field.typeText("\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:4))
        }
        app.buttons["助手"].tap()
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        try audit("assistants")
        app.buttons["团队"].tap()
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let row = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",team)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:8))
        try audit("teams")
        row.tap()
        XCTAssertTrue(app.staticTexts["团队群聊"].waitForExistence(timeout:5))
        XCTAssertFalse(app.staticTexts["任务协作房间"].exists)
        XCTAssertTrue(app.staticTexts["成员"].firstMatch.exists)
        try audit("members")
        edgeBack(app)
        XCTAssertTrue(row.waitForExistence(timeout:5))
        app.buttons["工作台"].tap()
        XCTAssertTrue(app.buttons["board.view"].waitForExistence(timeout:5))
        try audit("board")
        app.buttons["board.search.open"].tap()
        checkSearch(app.textFields["board.search"])
        app.buttons["产物"].tap()
        XCTAssertTrue(app.buttons["artifacts.options"].waitForExistence(timeout:10))
        try audit("artifacts")
        app.buttons["文件"].tap()
        XCTAssertTrue(app.textFields["搜索文件名或路径"].waitForExistence(timeout:5))
        try audit("files")
        let scope = app.buttons["个人文件"]
        XCTAssertGreaterThanOrEqual(scope.frame.height,43.99)
        tapLowerEdge(scope)
        let shared = app.buttons["团队文件"]
        XCTAssertTrue(shared.waitForExistence(timeout:5))
        XCTAssertEqual(shared.frame.midY,app.textFields["搜索文件名或路径"].frame.midY,accuracy:2)
        checkSearch(app.textFields["搜索文件名或路径"])
    }

    @MainActor
    func testAssistantContextAndEdgeBack() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_LIVE_UI"] == "1",
                          "Requires a signed-in test account. Opening the room marks messages read.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        capture("assistants")
        assistant.tap()
        let context = app.buttons["会话上下文"]
        XCTAssertTrue(context.waitForExistence(timeout:10))
        capture("conversation")
        context.tap()
        let interval = app.textFields["分钟"]
        XCTAssertTrue(interval.waitForExistence(timeout:10))
        let initial = interval.value as? String
        XCTAssertFalse(initial?.isEmpty ?? true)
        app.buttons["重新读取"].tap()
        XCTAssertTrue(app.buttons["保存"].wait(for:\.isEnabled,toEqual:true,timeout:10))
        XCTAssertEqual(interval.value as? String,initial)
        capture("context")
        if let file = ProcessInfo.processInfo.environment["AT_IOS_LIVE_IMAGE"], !file.isEmpty {
            let image = app.cells.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",file)).firstMatch
            XCTAssertTrue(image.waitForExistence(timeout:5))
            image.tap()
            XCTAssertTrue(app.buttons["下载或分享"].waitForExistence(timeout:10))
            capture("image")
            edgeBack(app)
            XCTAssertTrue(interval.waitForExistence(timeout:5))
        }
        app.buttons["返回会话"].tap()
        XCTAssertTrue(context.wait(for:\.isHittable,toEqual:true,timeout:5))
        let composer = app.textFields["chat.composer"]
        tapComposer(app,offset:21)
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout:5))
        XCTAssertTrue(composer.isHittable)
        if app.frame.intersection(keyboard.frame).height > 100 {
            XCTAssertLessThanOrEqual(composer.frame.maxY,keyboard.frame.minY)
            capture("keyboard")
        } else {
            capture("focus")
        }
        edgeBack(app)
        XCTAssertTrue(assistant.waitForExistence(timeout:8))
        XCTAssertTrue(assistant.isHittable)
        XCTAssertFalse(keyboard.exists)
        capture("back")
    }

    @MainActor
    func testMentionPickerDraft() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_MENTION_ROOM"] != nil,
                          "Requires a read assistant conversation. Only edits the local draft.")
        let name = try XCTUnwrap(env["AT_IOS_MENTION_ROOM"])
        let target = try XCTUnwrap(env["AT_IOS_MENTION_LOCALPART"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let field = app.textFields["chat.composer"]
        XCTAssertTrue(field.wait(for:\.isEnabled,toEqual:true,timeout:10))
        XCTAssertFalse(app.buttons["提及成员"].exists)
        let choice = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "mention.@" + target + ":")).firstMatch
        field.tap()
        field.typeText("hi @zzzz")
        XCTAssertTrue(app.staticTexts["没有匹配的成员"].waitForExistence(timeout:4))
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:4) + String(target.prefix(4)))
        XCTAssertTrue(choice.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(choice.label.contains("@" + target + ":"))
        XCTAssertGreaterThanOrEqual(choice.frame.height + 0.001,44)
        capture("mentionMatch")
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout:4))
        field.typeText("ok")
        let inserted = "hi @" + target + " ok"
        XCTAssertEqual(field.value as? String,inserted)
        capture("mentionSelected")
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:inserted.count) + "a@b")
        XCTAssertFalse(app.buttons["关闭成员选择"].exists)
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:3))
        XCTAssertFalse(app.buttons["发送"].isEnabled)
        if #available(iOS 18.0, *) {
            field.typeText("hi end")
            for _ in 0..<3 { field.typeKey(.leftArrow,modifierFlags:[]) }
            field.typeText("@ag")
            XCTAssertTrue(choice.wait(for:\.isHittable,toEqual:true,timeout:5))
            choice.tap()
            field.typeText("ok ")
            XCTAssertEqual(field.value as? String,inserted + " end")
            capture("mentionCursor")
            for _ in 0..<3 { field.typeKey(.rightArrow,modifierFlags:[]) }
            field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:inserted.count + 4))
            XCTAssertFalse(app.buttons["发送"].isEnabled)
        }
    }

    @MainActor @discardableResult
    private func openReadTeamRoom(_ app: XCUIApplication, team: String, showMembers: Bool = false) -> XCUIElement {
        XCTAssertTrue(app.buttons["团队"].waitForExistence(timeout:15))
        app.buttons["团队"].tap()
        let row = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",team)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:8))
        row.tap()
        XCTAssertTrue(app.staticTexts["团队群聊"].waitForExistence(timeout:5))
        XCTAssertFalse(row.label.contains("条未读消息"))
        XCTAssertFalse(app.staticTexts["任务协作房间"].exists)
        if showMembers { capture("members") }
        row.tap()
        return row
    }

    @MainActor
    func testAutomaticTeamReplyOmitsQuote() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_AUTO_REPLY"] != nil,
                          "Requires a previously read team conversation with a recent automatic agent reply.")
        let question = try XCTUnwrap(env["AT_IOS_AUTO_REPLY"])
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let answer = try XCTUnwrap(env["AT_IOS_AUTO_ANSWER"])
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        openReadTeamRoom(app,team:team)
        let response = app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",answer)).firstMatch
        XCTAssertTrue(response.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@",question)).firstMatch.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format:"label BEGINSWITH '引用，' AND label CONTAINS %@",question)).firstMatch.exists)
        capture("turnTeam")
    }

    @MainActor
    func testTeamFileReply() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_REPLY_REFERENCE"] != nil,
                          "Requires an already read group whose latest reply references a team file.")
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let name = try XCTUnwrap(env["AT_IOS_REPLY_REFERENCE"])
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        openReadTeamRoom(app,team:team)
        XCTAssertTrue(app.buttons["搜索会话"].wait(for:\.isEnabled,toEqual:true,timeout:10))
        let quotes = app.buttons.matching(NSPredicate(format:"label BEGINSWITH '引用，'"))
        XCTAssertTrue(quotes.firstMatch.waitForExistence(timeout:6))
        let quote = try XCTUnwrap(quotes.allElementsBoundByIndex.last { $0.isHittable })
        capture("reply")
        quote.tap()
        let link = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS %@",name,team)).firstMatch
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:12))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '引用的工作空间文件（'")).firstMatch.exists)
        capture("original")
        link.tap()
        XCTAssertTrue(app.buttons["下载或分享"].wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertTrue(app.staticTexts[team + " / 聊天附件"].exists)
        capture("originalPreview")
        edgeBack(app)
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:5))
        capture("originalBack")
    }

    @MainActor
    func testTeamFileDraft() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_DRAFT_REFERENCE"] != nil,
                          "Requires an already read team room and a file in the team's chat attachments. No send.")
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let file = try XCTUnwrap(env["AT_IOS_DRAFT_REFERENCE"])
        let member = try XCTUnwrap(env["AT_IOS_MENTION_LOCALPART"])
        let app = XCUIApplication()
        continueAfterFailure = false
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        let row = openReadTeamRoom(app,team:team)
        let field = app.textFields["chat.composer"]
        XCTAssertTrue(app.buttons["添加附件"].wait(for:\.isEnabled,toEqual:true,timeout:10))
        field.tap()
        field.typeText("@" + member)
        let choice = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "mention.@" + member + ":")).firstMatch
        XCTAssertTrue(choice.wait(for:\.isHittable,toEqual:true,timeout:6))
        choice.tap()
        field.typeText("check")
        let caption = try XCTUnwrap(field.value as? String)
        XCTAssertTrue(caption.contains("@" + member) && caption.hasSuffix("check"))
        app.buttons["添加附件"].tap()
        app.buttons["我的文件"].tap()
        XCTAssertTrue(app.buttons["个人文件"].waitForExistence(timeout:5))
        app.buttons["团队文件"].tap()
        if app.buttons[team].firstMatch.waitForExistence(timeout:1) { app.buttons[team].firstMatch.tap() }
        XCTAssertTrue(app.buttons["聊天附件"].waitForExistence(timeout:8))
        app.buttons["聊天附件"].tap()
        XCTAssertTrue(app.buttons[file].waitForExistence(timeout:8))
        capture("choose")
        app.buttons[file].tap()
        let remove = app.buttons["移除引用 " + file]
        let open = app.buttons["预览引用 " + team + " / " + file]
        XCTAssertTrue(remove.waitForExistence(timeout:5))
        capture("draft")
        XCTAssertTrue(open.isHittable)
        XCTAssertGreaterThanOrEqual(remove.frame.width,44)
        XCTAssertGreaterThanOrEqual(open.frame.height,44)
        open.tap()
        XCTAssertTrue(app.buttons["下载或分享"].wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertTrue(app.staticTexts[team + " / 聊天附件"].exists)
        capture("preview")
        edgeBack(app)
        XCTAssertTrue(remove.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual(field.value as? String,caption)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(field.frame.maxY,app.keyboards.firstMatch.frame.minY)
        }
        capture("returned")
        edgeBack(app)
        XCTAssertTrue(app.staticTexts["团队群聊"].waitForExistence(timeout:5))
        row.tap()
        XCTAssertTrue(remove.waitForExistence(timeout:6))
        XCTAssertEqual(field.value as? String,caption)
        capture("restored")
        remove.tap()
        XCTAssertTrue(open.waitForNonExistence(timeout:4))
        XCTAssertEqual(field.value as? String,caption)
        field.tap()
        for _ in 0..<caption.count { field.typeKey(.rightArrow,modifierFlags:[]) }
        field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:caption.count))
        capture("cleared")
        XCTAssertFalse(app.buttons["发送"].isEnabled)
    }

    @MainActor
    func testRoomPhotoGallery() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_GALLERY_HISTORY"] != nil,
                          "Requires an already read group and a search term preceding several photos.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openReadTeamRoom(app,team:try XCTUnwrap(env["AT_IOS_TEAM"]))
        let search = app.buttons["搜索会话"]
        XCTAssertTrue(search.wait(for:\.isEnabled,toEqual:true,timeout:10))
        search.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:4))
        let term = try XCTUnwrap(env["AT_IOS_GALLERY_HISTORY"])
        field.typeText(term)
        let hit = app.scrollViews["search.results"].buttons.matching(NSPredicate(format:"label CONTAINS %@",term)).firstMatch
        XCTAssertTrue(hit.wait(for:\.isHittable,toEqual:true,timeout:12))
        hit.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:5))
        let context = app.buttons["会话上下文"]
        XCTAssertTrue(context.wait(for:\.isHittable,toEqual:true,timeout:12))
        context.tap()
        let first = app.buttons["gallery.thumbnail.0"]
        let next = app.buttons["gallery.thumbnail.1"]
        let large = app.buttons["gallery.open"]
        XCTAssertTrue(app.buttons["返回会话"].waitForExistence(timeout:5))
        for _ in 0..<6 where !next.isHittable { app.collectionViews.firstMatch.swipeUp(velocity:.slow) }
        XCTAssertTrue(next.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(first.isSelected)
        XCTAssertGreaterThanOrEqual(next.frame.height,44)
        let share = app.buttons["gallery.share"]
        XCTAssertTrue(share.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertGreaterThanOrEqual(share.frame.height,43.99)
        XCTAssertGreaterThanOrEqual(share.frame.width,43.99)
        let firstShare = share.label
        let original = large.label
        capture("photos")
        next.tap()
        XCTAssertTrue(next.isSelected)
        XCTAssertFalse(first.isSelected)
        XCTAssertNotEqual(large.label,original)
        XCTAssertTrue(share.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertNotEqual(share.label,firstShare)
        XCTAssertEqual(share.label,large.label.replacingOccurrences(of:"查看原图 ",with:"分享原图 "))
        capture("switched")
        share.tap()
        XCTAssertTrue(app.images["activityImageView"].firstMatch.waitForExistence(timeout:8))
        capture("shareSheet")
        app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.18)).tap()
        XCTAssertTrue(next.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(next.isSelected)
        large.tap()
        XCTAssertTrue(app.buttons["下载或分享"].waitForExistence(timeout:10))
        capture("photoOriginal")
        edgeBack(app)
        XCTAssertTrue(next.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(next.isSelected)
        capture("photoBack")
    }

    @MainActor
    func testGroupFileReceipt() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_RECEIPT_FILE"] != nil,
                          "Requires an already read group with a unique file supplement caption containing the filename.")
        let name = try XCTUnwrap(env["AT_IOS_RECEIPT_FILE"])
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        openReadTeamRoom(app,team:team,showMembers:true)
        let open = app.buttons["搜索会话"]
        XCTAssertTrue(open.wait(for:\.isEnabled,toEqual:true,timeout:10))
        open.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:4))
        field.tap()
        field.typeText(name)
        let result = app.scrollViews["search.results"].buttons.matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:12))
        let id = String(result.identifier.drop(while:{ $0 != "$" }))
        XCTAssertFalse(id.isEmpty)
        capture("history")
        result.tap()
        let details = app.buttons["chat.readers." + id]
        XCTAssertTrue(details.wait(for:\.isHittable,toEqual:true,timeout:15))
        capture("located")
        XCTAssertTrue(details.label.hasPrefix("已读 "))
        XCTAssertFalse(details.label.contains("未读"))
        details.tap()
        XCTAssertTrue(app.buttons["返回会话"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["已加入当前执行"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["已读"].firstMatch.exists)
        capture("readers")
        let back = app.buttons["返回会话"]
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout:5))
        let file = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
        for _ in 0..<3 where !file.isHittable { app.scrollViews.firstMatch.swipeUp(velocity:.slow) }
        XCTAssertTrue(file.wait(for:\.isHittable,toEqual:true,timeout:5))
        capture("fileRow")
        file.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'FILE_'")).firstMatch.waitForExistence(timeout:8))
        capture("attachment")
    }

    @MainActor
    func testGroupReadCountOpensOrderedReaders() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_GROUP_READ_TEAM"] != nil,"Requires an already read group with an outgoing message.")
        let team = try XCTUnwrap(env["AT_IOS_GROUP_READ_TEAM"])
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        openReadTeamRoom(app,team:team)
        let receipts = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.readers.'"))
        XCTAssertTrue(receipts.firstMatch.waitForExistence(timeout:10))
        let last = try XCTUnwrap(receipts.allElementsBoundByIndex.last { $0.isHittable })
        XCTAssertTrue(last.label.hasPrefix("已读 "))
        XCTAssertFalse(last.label.contains("未读"))
        capture("groupReadCount")
        last.tap()
        XCTAssertTrue(app.buttons["返回会话"].waitForExistence(timeout:6))
        let read = app.staticTexts["已读"].firstMatch
        let unread = app.staticTexts["未读"].firstMatch
        XCTAssertTrue(read.exists)
        XCTAssertTrue(unread.exists)
        XCTAssertLessThan(read.frame.minY,unread.frame.minY)
        capture("groupReaders")
    }

    @MainActor
    func testAssistantPrivateAddressIsHiddenInTheBubble() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_PRIVATE_ASSISTANT"] != nil,"Requires a signed-in assistant room with a stored addressed message.")
        let name = try XCTUnwrap(env["AT_IOS_PRIVATE_ASSISTANT"])
        let text = try XCTUnwrap(env["AT_IOS_PRIVATE_TEXT"])
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        try openAssistant(app,name:name,throughReminder:false)
        let bubble = app.staticTexts[text].firstMatch
        XCTAssertTrue(bubble.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH '@' AND label ENDSWITH %@", text)).firstMatch.exists)
        capture("assistantPrivateAddress")
    }

    @MainActor
    private func openAssistant(_ app: XCUIApplication, name: String, throughReminder: Bool) throws {
        if throughReminder {
            let panel = app.buttons.matching(NSPredicate(format:"label BEGINSWITH '待处理与提醒'")).firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout:15))
            panel.tap()
            let reminder = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'inbox.reminder/' AND label CONTAINS %@",name)).firstMatch
            XCTAssertTrue(reminder.waitForExistence(timeout:5))
            reminder.tap()
            XCTAssertTrue(app.buttons["↓ 回到最新"].waitForExistence(timeout:10))
        } else {
            let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
            XCTAssertTrue(room.waitForExistence(timeout:15))
            room.tap()
        }
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testVoiceFeedbackAboveChat() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_CONTINUOUS"] == "1")
        let app = XCUIApplication()
        let command = "打开我的团队"
        app.launchEnvironment["AT_UI_TEST_VOICE_TRANSCRIPTS"] = command
        app.launch()
        try openAssistant(app,name:"Teami",throughReminder:false)
        let mic = app.buttons["navigation.voice"].firstMatch
        if !mic.waitForExistence(timeout:3) { app.buttons["chat.tools"].firstMatch.tap() }
        let middle = app.frame.midY
        mic.tap()
        let transcript = app.staticTexts["navigation.transcript"]
        // The transient feedback may disappear between two accessibility queries.
        let snapshot = try transcript.snapshot()
        XCTAssertEqual(snapshot.label,command)
        XCTAssertFalse(snapshot.frame.isEmpty)
        XCTAssertLessThan(snapshot.frame.midY,middle)
        capture("voice-feedback-single")
        XCTAssertTrue(app.buttons["会话上下文"].waitForNonExistence(timeout:6))
        XCTAssertTrue(transcript.waitForNonExistence(timeout:3))
    }

    @MainActor
    func testContinuousVoiceAcrossPages() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_CONTINUOUS"] == "1",
                          "Uses a signed-in simulator with an AgentTeams assistant.")
        let app = XCUIApplication()
        app.launchEnvironment["AT_UI_CONTINUOUS_TRANSCRIPTS"] = "打开我的团队\n打开Teami\n暂停监听"
        app.launch()
        try openAssistant(app,name:"Teami",throughReminder:false)
        let mic = app.buttons["navigation.voice"].firstMatch
        if !mic.waitForExistence(timeout:3) { app.buttons["chat.tools"].firstMatch.tap() }
        let contextY = app.buttons["会话上下文"].firstMatch.frame.midY
        mic.press(forDuration:0.85)
        let ring = app.buttons["navigation.voice.active"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout:3))
        let end = app.buttons["结束持续语音"].firstMatch
        XCTAssertFalse(end.exists)
        XCTAssertEqual(contextY,app.buttons["会话上下文"].firstMatch.frame.midY,accuracy:1)
        capture("voice-ring")
        XCTAssertTrue(app.buttons["会话上下文"].waitForNonExistence(timeout:6))
        XCTAssertTrue(ring.exists)
        XCTAssertTrue(app.buttons["会话上下文"].waitForExistence(timeout:7))
        XCTAssertTrue(app.buttons["继续监听"].firstMatch.waitForExistence(timeout:6))
        capture("voice-paused")
        app.buttons["继续监听"].firstMatch.tap()
        XCTAssertTrue(end.waitForNonExistence(timeout:3))
        ring.tap()
        XCTAssertTrue(end.waitForExistence(timeout:3))
        end.tap()
        XCTAssertTrue(ring.waitForNonExistence(timeout:3))
    }
    #endif

    @MainActor
    func testLiveAssistantActions() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_LIVE_UI"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try openAssistant(app,name:"Teami",throughReminder:false)
        let avatar = app.buttons["chat.heading"]
        XCTAssertTrue(avatar.waitForExistence(timeout:10))
        XCTAssertEqual(avatar.label,"Teami、AgentTeams 平台助手")
        XCTAssertEqual(avatar.frame.midX,app.frame.midX,accuracy:3)
        let squads = app.buttons["chat.squads.menu"]
        XCTAssertFalse(squads.exists)
        avatar.tap()
        XCTAssertTrue(app.buttons["提醒设置"].waitForExistence(timeout:5))
        XCTAssertFalse(squads.exists)
        capture("identity-actions")
    }

    @MainActor
    func testLongProcessIndependentSteps() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_ROOM"] != nil,
                          "Requires an already read room with a long completed process.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        try openAssistant(app,name:name,throughReminder:false)
        let timeline = app.scrollViews["chat.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        let cards = app.buttons.matching(identifier:"chat.process")
        for _ in 0..<8 {
            if cards.allElementsBoundByIndex.contains(where:{ $0.isHittable }) { break }
            timeline.swipeDown(velocity:.slow)
        }
        let summary = try XCTUnwrap(cards.allElementsBoundByIndex.last(where:{ $0.isHittable }))
        if summary.value as? String == "已折叠" { summary.tap() }
        let panel = app.scrollViews["chat.process.steps"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout:5))
        XCTAssertEqual(panel.frame.height,135,accuracy:1)
        let rows = panel.buttons.matching(NSPredicate(format:"identifier == 'chat.tool' OR identifier BEGINSWITH 'chat.thinking.'"))
        let bounds = panel.frame
        let dock = app.buttons["navigation.voice"].firstMatch
        if dock.exists { XCTAssertLessThanOrEqual(bounds.maxX,dock.frame.minX) }
        capture("process-bounds")
        let visible = rows.allElementsBoundByIndex.filter {
            let point = CGPoint(x:$0.frame.midX,y:$0.frame.midY)
            return bounds.contains(point) && $0.isHittable
        }
        XCTAssertGreaterThanOrEqual(visible.count,2)
        let first = visible[visible.count-2], last = visible[visible.count-1]
        XCTAssertEqual(first.frame.height,27,accuracy:1)
        XCTAssertEqual(last.frame.height,27,accuracy:1)
        let previousY = first.frame.midY
        last.tap()
        XCTAssertEqual(last.value as? String,"已展开")
        XCTAssertEqual(first.value as? String,"已折叠")
        last.tap()
        XCTAssertEqual(last.value as? String,"已折叠")
        first.tap()
        XCTAssertEqual(first.value as? String,"已展开")
        XCTAssertEqual(last.value as? String,"已折叠")
        first.tap()
        capture("independent-steps")
        panel.swipeDown()
        XCTAssertGreaterThan(abs(first.frame.midY - previousY),20)
    }

    @MainActor
    func testCompactExecutionTimeline() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_COMPACT_TIMELINE"] == "1",
                          "Requires an already read assistant turn with a narration, one tool and a final answer.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try openAssistant(app,name:"Teami",throughReminder:false)
        let matches = app.buttons.matching(NSPredicate(format:"identifier == 'chat.process' AND label CONTAINS '2 步' AND label CONTAINS '1 次工具'"))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout:10))
        let summary = try XCTUnwrap(matches.allElementsBoundByIndex.last { $0.isHittable && $0.frame.minY >= app.navigationBars.firstMatch.frame.maxY })
        XCTAssertEqual(summary.value as? String,"已折叠")
        XCTAssertGreaterThanOrEqual(summary.frame.height,31.99)
        let clock = app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.' AND label CONTAINS '用时'")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:5))
        capture("turnFolded")
        summary.tap()
        let step = app.buttons["chat.tool"].firstMatch
        XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:5))
        let thought = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.thinking.'")).firstMatch
        XCTAssertTrue(thought.waitForExistence(timeout:4))
        XCTAssertEqual(step.frame.height,27,accuracy:1)
        XCTAssertEqual(thought.frame.height,27,accuracy:1)
        thought.tap()
        XCTAssertEqual(thought.value as? String,"已展开")
        XCTAssertEqual(step.value as? String,"已折叠")
        XCTAssertFalse(app.buttons["复制参数"].exists)
        thought.tap()
        XCTAssertEqual(thought.value as? String,"已折叠")
        capture("turnOpen")
        let y = step.frame.minY
        step.tap()
        XCTAssertEqual(step.value as? String,"已展开")
        XCTAssertEqual(thought.value as? String,"已折叠")
        capture("turnDetail")
        XCTAssertEqual(step.frame.minY,y,accuracy:2)
        XCTAssertTrue(step.isHittable)
        step.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.78)).tap()
        XCTAssertTrue(app.buttons["复制参数"].waitForNonExistence(timeout:4))
        summary.tap()
        XCTAssertTrue(step.waitForNonExistence(timeout:4))
        XCTAssertEqual(summary.value as? String,"已折叠")
        XCTAssertTrue(clock.exists)
    }

    @MainActor
    func testContextUsagePanelShowsTokenCountsAndPercentage() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_CONTEXT_SAMPLE"] == "1", "Requires the local context sample.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try openAssistant(app,name:try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"]),throughReminder:false)
        let meter = app.buttons["chat.context"]
        XCTAssertTrue(meter.waitForExistence(timeout:10))
        meter.tap()
        XCTAssertTrue(app.staticTexts["已用 / 总量 · 占用率"].waitForExistence(timeout:5))
        XCTAssertTrue(app.staticTexts["36.2K / 258.4K · 14%"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label ENDSWITH %@", "优化上下文")).firstMatch.exists)
        capture("chatContextUsage")
    }

    @MainActor
    func testChatReadingAndMultilineDraft() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_DRAFT"] == "1",
                          "Requires an already read assistant conversation with an empty draft.")
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        try openAssistant(app,name:try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"]),throughReminder:false)
        let input = app.textFields["chat.composer"]
        let send = app.buttons["发送"]
        XCTAssertTrue(input.wait(for:\.isEnabled,toEqual:true,timeout:10))
        XCTAssertTrue(send.exists && !send.isEnabled)
        XCTAssertTrue(["","输入消息…"].contains(input.value as? String ?? ""))
        let attach = app.buttons["添加附件"]
        let context = app.buttons["chat.context"]
        XCTAssertFalse(app.buttons["提及成员"].exists)
        XCTAssertEqual(attach.frame.maxX,context.frame.minX,accuracy:0.01)
        if env["AT_IOS_AX_SIZE"] == nil {
            for tool in [attach,context] {
                XCTAssertEqual(tool.frame.width,30,accuracy:0.5)
                XCTAssertGreaterThanOrEqual(tool.frame.height + 0.01,44)
            }
            XCTAssertEqual(app.buttons["语音输入"].frame.width,36,accuracy:0.5)
        }
        XCTAssertEqual(attach.frame.midY,input.frame.midY,accuracy:2)
        let header = app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout:5))
        capture("chatReading")
        attach.tap()
        let files = app.buttons["选择文件"]
        XCTAssertTrue(files.waitForExistence(timeout:4))
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.25)).tap()
        XCTAssertTrue(files.waitForNonExistence(timeout:4))
        input.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5))
        XCTAssertLessThan(input.frame.maxY,context.frame.minY)
        let sample = "AgentTeams\n12345"
        input.typeText(sample)
        XCTAssertEqual(input.value as? String,sample)
        XCTAssertTrue(send.isEnabled)
        XCTAssertLessThanOrEqual(input.frame.maxY,app.keyboards.firstMatch.frame.minY)
        XCTAssertGreaterThanOrEqual(send.frame.height + 0.001,44)
        print("Draft bounds",input.frame,send.frame)
        capture("chatDraft")
        input.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:sample.count))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(["","输入消息…"].contains(input.value as? String ?? ""))
    }

    @MainActor
    func testPublishedArtifactSearch() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_PUBLISHED_FILE"] != nil,
                          "Requires a read assistant conversation with a published artifact.")
        let name = try XCTUnwrap(env["AT_IOS_PUBLISHED_FILE"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        try openAssistant(app,name:try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"]),throughReminder:false)
        let search = app.buttons["搜索会话"]
        XCTAssertTrue(search.wait(for:\.isEnabled,toEqual:true,timeout:10))
        search.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.typeText("teamharness.artifact")
        let hit = app.scrollViews["search.results"].buttons.matching(NSPredicate(format:"value == %@",name)).firstMatch
        XCTAssertTrue(hit.wait(for:\.isHittable,toEqual:true,timeout:12))
        capture("publishedSearch")
        hit.tap()
        let step = app.buttons["chat.tool.match"]
        XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:12))
        XCTAssertTrue(step.label.contains("发布产物 · " + name))
        XCTAssertGreaterThanOrEqual(step.frame.height,43.99)
        capture("publishedStep")
        step.tap()
        XCTAssertTrue(app.staticTexts["teamharness.artifact"].waitForExistence(timeout:6))
        XCTAssertTrue(app.buttons["复制结果"].waitForExistence(timeout:5))
        capture("publishedDetails")
    }

    @MainActor
    func testExternalToolSearch() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_EXTERNAL_SEARCH"] == "1",
                          "Requires an already read room with GitHub search and file calls.")
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        try openAssistant(app,name:try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"]),throughReminder:false)
        for term in ["search_pull_requests","get_file_contents","issue_read"] {
            let search = app.buttons["搜索会话"]
            XCTAssertTrue(search.wait(for:\.isEnabled,toEqual:true,timeout:10))
            search.tap()
            let field = app.textFields["搜索本会话消息"]
            XCTAssertTrue(field.waitForExistence(timeout:5))
            field.typeText(term)
            let list = app.scrollViews["search.results"]
            let results = list.buttons.matching(NSPredicate(format:"label CONTAINS %@",term))
            let hit = results.firstMatch
            XCTAssertTrue(hit.wait(for:\.isHittable,toEqual:true,timeout:10))
            let hint = try XCTUnwrap(hit.value as? String)
            XCTAssertFalse(hint.isEmpty)
            if term == "search_pull_requests" {
                XCTAssertTrue(hint.contains("条结果 · "))
            } else if term == "issue_read" {
                XCTAssertTrue(hint.hasPrefix("#"))
            } else { XCTAssertTrue(hint.contains("/")) }
            capture(term + "Results")
            hit.tap()
            let step = app.buttons.matching(NSPredicate(format:"identifier == 'chat.tool.match' AND label CONTAINS %@",term)).firstMatch
            XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:10))
            XCTAssertTrue(step.label.contains(hint))
            XCTAssertGreaterThanOrEqual(step.frame.height,44)
            XCTAssertGreaterThanOrEqual(step.frame.minY,search.frame.maxY)
            XCTAssertLessThanOrEqual(step.frame.maxY,app.buttons["↓ 回到最新"].frame.minY)
            let frame = step.frame
            print("Tool bounds",term,frame)
            capture(term + "Hit")
            step.tap()
            XCTAssertTrue(app.buttons["复制参数"].waitForExistence(timeout:5))
            let copy = app.buttons[term == "get_file_contents" ? "复制预览" : "复制结果"]
            XCTAssertTrue(copy.waitForExistence(timeout:5))
            capture(term + "Detail")
            XCTAssertEqual(step.frame.height,frame.height,accuracy:1)
            XCTAssertEqual(step.frame.minY,frame.minY,accuracy:2)
            step.tap()
            XCTAssertEqual(step.frame.height,frame.height,accuracy:1)
        }
    }

    @MainActor
    private func revealToolControl(_ target: XCUIElement, in app: XCUIApplication) {
        let viewport = app.scrollViews.firstMatch.frame
        let center = app.coordinate(withNormalizedOffset:.zero)
        for _ in 0..<12 {
            let rect = target.frame
            if viewport.contains(rect) && target.isHittable { break }
            let limit = viewport.height * 0.62
            let delta = max(-limit,min(limit,rect.midY - viewport.midY))
            let from = center.withOffset(CGVector(dx:viewport.minX + 24,dy:viewport.midY + delta / 2))
            let to = center.withOffset(CGVector(dx:viewport.minX + 24,dy:viewport.midY - delta / 2))
            from.press(forDuration:0.05,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        XCTAssertTrue(target.isHittable)
        XCTAssertTrue(viewport.contains(target.frame))
    }

    @MainActor
    func testCommandSearchRevealsExactStep() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_COMMAND_EVENT"] != nil,
                          "Requires an indexed terminal call in a previously read room or AT_IOS_REMINDER_DRAFT=1 for an unread reminder.")
        let event = try XCTUnwrap(env["AT_IOS_COMMAND_EVENT"])
        let code = try XCTUnwrap(env["AT_IOS_COMMAND_EXIT"])
        let name = try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        try openAssistant(app,name:name,throughReminder:env["AT_IOS_REMINDER_DRAFT"] == "1")
        let search = app.buttons["搜索会话"]
        XCTAssertTrue(search.wait(for:\.isEnabled,toEqual:true,timeout:10))
        search.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.typeText("execute_command")
        let list = app.scrollViews["search.results"]
        let hit = list.buttons.matching(NSPredicate(format:"identifier ENDSWITH %@", "." + event)).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout:10))
        for _ in 0..<5 {
            if hit.exists && hit.isHittable { break }
            let from = list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.76))
            let to = list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.28))
            from.press(forDuration:0.05,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        XCTAssertTrue(hit.isHittable)
        XCTAssertTrue((hit.value as? String)?.contains("退出码 " + code) == true)
        print("Command hit",hit.frame,"list",list.frame)
        capture("commandSearch")
        hit.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:5))
        let step = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.tool.match' AND label CONTAINS '运行命令'")).firstMatch
        XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:12))
        XCTAssertTrue(step.label.contains("退出码 " + code))
        XCTAssertTrue(step.label.contains(code == "0" ? "成功" : "失败"))
        XCTAssertTrue(app.buttons["↓ 回到最新"].exists)
        XCTAssertGreaterThanOrEqual(step.frame.height,43.99)
        let collapsed = step.frame
        if env["AT_IOS_AX_SIZE"] == nil, code != "0" {
            XCTAssertEqual(collapsed.height,44,accuracy:1)
        }
        print("Command frame",collapsed)
        capture("commandHit")
        XCTAssertGreaterThanOrEqual(collapsed.minY,search.frame.maxY)
        XCTAssertLessThanOrEqual(collapsed.maxY,app.buttons["↓ 回到最新"].frame.minY)
        step.tap()
        XCTAssertTrue(app.staticTexts["execute_command"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["复制参数"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["复制结果"].waitForExistence(timeout:5))
        if code != "0" {
            XCTAssertTrue(app.staticTexts["失败 · 退出码 " + code].exists)
        }
        capture("commandDetail")
        let sheet = env["AT_IOS_AX_SIZE"] != nil && code != "0"
        if !sheet {
            XCTAssertEqual(step.frame.height,collapsed.height,accuracy:1)
            XCTAssertEqual(step.frame.minY,collapsed.minY,accuracy:2)
            XCTAssertGreaterThanOrEqual(app.staticTexts["execute_command"].frame.minY,step.frame.maxY - 1)
            XCTAssertEqual(step.value as? String,"已展开")
        }
        if env["AT_IOS_AX_SIZE"] != nil {
            for target in [app.buttons["复制参数"],app.buttons["复制结果"]] + (sheet ? [] : [step]) {
                revealToolControl(target,in:app)
                XCTAssertGreaterThanOrEqual(target.frame.height,43.99)
                if target.label == "复制结果" { capture("commandOutput") }
            }
        }
        let beforeCollapse = sheet ? collapsed.minY : step.frame.minY
        if sheet { app.buttons["tool.closeFailure"].tap() } else { step.tap() }
        XCTAssertTrue(app.buttons["复制参数"].waitForNonExistence(timeout:4))
        XCTAssertEqual(step.value as? String,"已折叠")
        XCTAssertEqual(step.frame.minY,beforeCollapse,accuracy:2)
        if env["AT_IOS_HISTORY_DRAFT"] == "1" {
            let input = app.textFields["chat.composer"]
            XCTAssertTrue(input.waitForExistence(timeout:4))
            let send = app.buttons["发送"]
            XCTAssertTrue(send.exists && !send.isEnabled)
            XCTAssertTrue(["","输入消息…"].contains(input.value as? String ?? ""))
            input.tap()
            let sample = "12345678901234567890"
            input.typeText(sample)
            XCTAssertEqual(input.value as? String,sample)
            XCTAssertTrue(send.isEnabled)
            XCTAssertEqual(step.frame.minY,beforeCollapse,accuracy:2)
            capture("historyText")
            input.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:sample.count))
            XCTAssertFalse(send.isEnabled)
            XCTAssertEqual(step.value as? String,"已折叠")
            XCTAssertEqual(step.frame.minY,beforeCollapse,accuracy:2)
            capture("historyClear")
        }
        edgeBack(app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH '待处理与提醒'")).firstMatch.waitForExistence(timeout:5))
    }

    @MainActor
    func testRoomSearchAcrossPages() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_SEARCH_ROOM"] != nil,
                          "Requires indexed history and either a previously read room or AT_IOS_REMINDER_DRAFT=1 with an unread reminder.")
        let name = try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        let preserveUnread = env["AT_IOS_REMINDER_DRAFT"] == "1"
        try openAssistant(app,name:name,throughReminder:preserveUnread)
        let open = app.buttons["搜索会话"]
        XCTAssertTrue(open.wait(for:\.isEnabled,toEqual:true,timeout:10))
        open.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:4))
        if preserveUnread {
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5))
            app.buttons["关闭搜索"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout:5))
            XCTAssertTrue(app.buttons["↓ 回到最新"].waitForExistence(timeout:5))
            open.tap()
            XCTAssertTrue(field.waitForExistence(timeout:5))
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5))
        }
        field.tap()
        field.typeText("0")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '已加载'")).firstMatch.waitForExistence(timeout:4))
        field.typeText(XCUIKeyboardKey.delete.rawValue + "1853")
        let more = app.buttons["更多结果"]
        XCTAssertTrue(more.wait(for:\.isEnabled,toEqual:true,timeout:12))
        let scope = app.staticTexts["search.scope"]
        XCTAssertTrue(scope.label.contains("本会话"))
        let list = app.scrollViews["search.results"]
        XCTAssertTrue(list.waitForExistence(timeout:4))
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
        XCTAssertLessThanOrEqual(list.frame.maxY,bottom + 1)
        XCTAssertGreaterThan(list.frame.height,(bottom - list.frame.minY) * 0.8)
        XCTAssertFalse(app.buttons["↓ 回到最新"].exists)
        print("Search viewport",list.frame.height,"available",bottom - list.frame.minY)
        capture("searchPage")
        let prior = scope.label
        more.tap()
        let changed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",prior),object:scope)
        wait(for:[changed],timeout:12)
        XCTAssertTrue(app.buttons["搜索更早消息"].waitForExistence(timeout:10))
        let completeScope = scope.label
        capture("searchComplete")
        let summary = env["AT_IOS_SEARCH_SUMMARY"]
        let expected = summary ?? env["AT_IOS_SEARCH_EVENT"]
        let remote = list.buttons.matching(expected.map { NSPredicate(format:"identifier == %@", "search.remote." + $0) }
            ?? NSPredicate(format:"identifier BEGINSWITH 'search.remote.'"))
        var visible: XCUIElement?
        for _ in 0..<6 {
            let bounds = list.frame
            visible = remote.allElementsBoundByIndex.first { bounds.contains(CGPoint(x:$0.frame.midX,y:$0.frame.midY)) && $0.isHittable }
            if visible != nil { break }
            let from = list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.75))
            let to = list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.25))
            from.press(forDuration:0.05,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.25)
        }
        let earlier = try XCTUnwrap(visible)
        XCTAssertTrue(earlier.label.contains("1853"))
        XCTAssertGreaterThanOrEqual(earlier.frame.height + 0.001,44)
        XCTAssertEqual(scope.label,completeScope)
        capture("searchEarlier")
        earlier.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:4))
        let latest = app.buttons["↓ 回到最新"]
        XCTAssertTrue(latest.waitForExistence(timeout:20))
        if let summary {
            let header = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label CONTAINS '1853'","chat.thinking.event:" + summary + ":")).firstMatch
            XCTAssertTrue(header.wait(for:\.isHittable,toEqual:true,timeout:6))
            XCTAssertEqual(header.value as? String,"已展开")
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.thinking.'")).firstMatch.exists)
            XCTAssertGreaterThanOrEqual(header.frame.height,43.99)
            XCTAssertFalse(app.buttons["复制参数"].exists)
            let before = header.frame
            header.tap()
            XCTAssertEqual(header.value as? String,"已折叠")
            XCTAssertEqual(header.frame.minY,before.minY,accuracy:2)
            capture("searchSummaryClosed")
            header.tap()
            XCTAssertEqual(header.value as? String,"已展开")
            XCTAssertEqual(header.frame.minY,before.minY,accuracy:2)
        } else {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS '1853'")).firstMatch.waitForExistence(timeout:5))
            if let expected {
                XCTAssertTrue(app.staticTexts["chat.time." + expected].wait(for:\.isHittable,toEqual:true,timeout:6))
            }
        }
        capture("searchJump")
        if let tool = env["AT_IOS_FAILED_TOOL"], summary != nil {
            let step = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS '失败' AND NOT (label CONTAINS '次工具')",tool)).firstMatch
            let large = env["AT_IOS_AX_SIZE"] != nil
            if large {
                XCTAssertTrue(step.waitForExistence(timeout:5))
                revealToolControl(step,in:app)
            }
            XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:5))
            let y = step.frame.minY
            XCTAssertGreaterThanOrEqual(step.frame.height,43.99)
            let prior = app.buttons.matching(NSPredicate(format:"label CONTAINS '获取任务上下文' AND label CONTAINS '成功'")).firstMatch
            XCTAssertTrue(prior.waitForExistence(timeout:3))
            XCTAssertFalse(step.label.contains("failed to get commit"))
            if env["AT_IOS_AX_SIZE"] == nil {
                XCTAssertEqual(step.frame.height,44,accuracy:1)
                XCTAssertEqual(prior.frame.height,step.frame.height,accuracy:1)
            }
            XCTAssertGreaterThanOrEqual(y - prior.frame.maxY,0)
            print("AX failure step", y, step.frame.height, "prior", prior.frame.height, "gap", y - prior.frame.maxY)
            step.tap()
            let reason = app.staticTexts["失败原因"].firstMatch
            if large {
                XCTAssertTrue(reason.waitForExistence(timeout:5))
                revealToolControl(reason,in:app)
            }
            XCTAssertTrue(reason.wait(for:\.isHittable,toEqual:true,timeout:5))
            XCTAssertTrue(app.buttons["复制参数"].waitForExistence(timeout:3))
            let copy = app.buttons["复制结果"]
            XCTAssertTrue(copy.waitForExistence(timeout:3))
            capture("failureDetail")
            if large { revealToolControl(copy,in:app) }
            else if !copy.isHittable {
                let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.71))
                let to = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.45))
                from.press(forDuration:0.05,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.25)
            }
            XCTAssertTrue(copy.wait(for:\.isHittable,toEqual:true,timeout:3))
            XCTAssertGreaterThanOrEqual(copy.frame.height,43.99)
            if !large { XCTAssertFalse(copy.frame.intersects(latest.frame)) }
            capture("failureResult")
            let before = large ? y : step.frame.minY
            if large { app.buttons["tool.closeFailure"].tap() } else {
                XCTAssertTrue(step.isHittable)
                step.tap()
            }
            XCTAssertTrue(reason.waitForNonExistence(timeout:4))
            print("AX failure collapsed", before, step.frame.minY)
            XCTAssertEqual(before,step.frame.minY,accuracy:2)
            capture("failureCollapsed")
        }
        if preserveUnread {
            edgeBack(app)
            let panel = app.buttons.matching(NSPredicate(format:"label BEGINSWITH '待处理与提醒'")).firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout:5))
            return
        }
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout:6))
        capture("searchBack")
    }

    @MainActor
    func testStoppedReplyHistory() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_STOP_REPLY"] != nil,
                          "Requires an existing stopped response in a previously read assistant room.")
        let name = try XCTUnwrap(env["AT_IOS_SEARCH_ROOM"])
        let query = try XCTUnwrap(env["AT_IOS_STOP_REPLY"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let search = app.buttons["搜索会话"]
        XCTAssertTrue(search.waitForExistence(timeout:10))
        search.tap()
        let field = app.textFields["搜索本会话消息"]
        XCTAssertTrue(field.waitForExistence(timeout:5))
        field.tap()
        field.typeText(query)
        let answer = app.scrollViews["search.results"].buttons.matching(
            NSPredicate(format:"label CONTAINS %@ AND label CONTAINS '秒'",query)).firstMatch
        XCTAssertTrue(answer.wait(for:\.isHittable,toEqual:true,timeout:12))
        let eventID = String(answer.identifier.drop(while:{ $0 != "$" }))
        XCTAssertTrue(eventID.hasPrefix("$"))
        capture("stopSearch")
        answer.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout:5))
        let header = app.staticTexts["chat.time." + eventID]
        XCTAssertTrue(header.waitForExistence(timeout:20))
        XCTAssertTrue(header.label.hasSuffix("、已停止"))
        XCTAssertFalse(app.buttons["停止"].exists)
        capture("stopReceipt")
        let back = app.buttons["↓ 回到最新"]
        XCTAssertTrue(back.wait(for:\.isHittable,toEqual:true,timeout:6))
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout:6))
        capture("stopLatest")
    }

    @MainActor
    func testResolvedCodexApproval() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_APPROVAL_ROOM"] != nil,
                          "Requires an assistant with a recent, already approved Codex request.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let name = try XCTUnwrap(env["AT_IOS_APPROVAL_ROOM"])
        let preserveUnread = env["AT_IOS_REMINDER_DRAFT"] == "1"
        try openAssistant(app,name:name,throughReminder:preserveUnread)
        let search = app.buttons["搜索会话"]
        XCTAssertTrue(search.waitForExistence(timeout:10))
        search.tap()
        let input = app.textFields["搜索本会话消息"]
        XCTAssertTrue(input.waitForExistence(timeout:5))
        input.tap()
        input.typeText("Codex needs human input")
        let result = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Codex needs human input")).firstMatch
        let earlier = app.buttons["搜索更早消息"]
        for _ in 0..<3 where !result.exists {
            guard earlier.waitForExistence(timeout:5) else { break }
            earlier.tap()
            if result.waitForExistence(timeout:2) { break }
        }
        XCTAssertTrue(result.waitForExistence(timeout:5))
        result.tap()
        XCTAssertTrue(app.staticTexts["已批准"].wait(for:\.isHittable,toEqual:true,timeout:8))
        XCTAssertFalse(app.buttons["允许本次"].exists)
        let details = app.buttons["查看工具参数"]
        XCTAssertTrue(details.waitForExistence(timeout:5))
        capture("approval")
        details.tap()
        XCTAssertTrue(app.buttons["收起工具参数"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["拒绝"].exists)
        capture("approvalDetails")
        if let tool = env["AT_IOS_HISTORY_TOOL"], !tool.isEmpty {
            app.buttons["收起工具参数"].tap()
            let process = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND label CONTAINS '次工具'",tool)).firstMatch
            XCTAssertTrue(process.waitForExistence(timeout:5))
            XCTAssertEqual(process.value as? String,"已折叠")
            XCTAssertGreaterThanOrEqual(process.frame.height,43.99)
            print("Process height", process.frame.height, "width", process.frame.width)
            capture("processSummary")
            process.tap()
            XCTAssertEqual(process.value as? String,"已展开")
            let step = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ AND NOT (label CONTAINS '次工具')",tool)).firstMatch
            XCTAssertTrue(step.wait(for:\.isHittable,toEqual:true,timeout:5))
            XCTAssertGreaterThanOrEqual(step.frame.height,43.99)
            XCTAssertGreaterThanOrEqual(step.frame.minY,process.frame.maxY - 0.01)
            print("Tool height",step.frame.height,"gap",step.frame.minY - process.frame.maxY)
            capture("processSteps")
            step.tap()
            XCTAssertTrue(app.buttons["复制参数"].waitForExistence(timeout:5))
            let copy = app.buttons["复制结果"].exists ? app.buttons["复制结果"] : app.buttons["复制预览"]
            let latest = app.buttons["↓ 回到最新"]
            XCTAssertTrue(latest.waitForExistence(timeout:5))
            XCTAssertLessThanOrEqual(app.scrollViews.firstMatch.frame.maxY,latest.frame.minY + 1)
            let from = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.62))
            let to = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.39))
            from.press(forDuration:0.05,thenDragTo:to)
            XCTAssertTrue(copy.wait(for:\.isHittable,toEqual:true,timeout:5))
            XCTAssertGreaterThanOrEqual(copy.frame.height,43.99)
            XCTAssertFalse(copy.frame.intersects(latest.frame))
            capture("externalTool")
            let expand = app.buttons["展开全文"].firstMatch
            if expand.exists && expand.isHittable {
                expand.tap()
                XCTAssertTrue(app.buttons["收起"].waitForExistence(timeout:5))
                capture("expandedTool")
            }
            if preserveUnread { return }
            latest.tap()
            XCTAssertTrue(latest.waitForNonExistence(timeout:5))
        }
    }

    @MainActor
    func testCancelEditPreservesDraft() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_EDIT_DRAFT"] == "1",
                          "Requires a signed-in platform assistant room with an editable message. Does not submit.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        assistant.tap()
        let field = app.textFields["chat.composer"]
        XCTAssertTrue(field.waitForExistence(timeout:10))
        field.tap()
        field.typeText("Keep 812")
        let own = app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.' AND label BEGINSWITH '你、'")).firstMatch
        let start = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.24))
        let end = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.53))
        for _ in 0..<6 where !own.exists || !own.isHittable {
            start.press(forDuration:0.06,thenDragTo:end)
        }
        XCTAssertTrue(own.isHittable)
        capture("beforeEdit")
        own.press(forDuration:0.8)
        let edit = app.buttons["编辑"]
        XCTAssertTrue(edit.waitForExistence(timeout:5))
        edit.tap()
        XCTAssertTrue(app.staticTexts["编辑消息"].waitForExistence(timeout:5))
        XCTAssertNotEqual(field.value as? String,"Keep 812")
        capture("duringEdit")
        app.buttons["取消"].tap()
        XCTAssertTrue(app.staticTexts["编辑消息"].waitForNonExistence(timeout:4))
        capture("cancelledEdit")
        XCTAssertEqual(field.value as? String,"Keep 812")
    }

    @MainActor
    func testVoiceDraftCancellation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_VOICE_DRAFT"] == "1",
                          "Requires a signed-in simulator without voice permissions. Does not record or send.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        assistant.tap()
        let composer = app.textFields["chat.composer"]
        let mic = app.buttons["语音输入"]
        XCTAssertTrue(mic.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertEqual(mic.value as? String,"未授权")
        composer.tap()
        composer.typeText("Draft 29")
        mic.tap()
        let chinese = app.buttons["中文"]
        let english = app.buttons["English"]
        XCTAssertTrue(chinese.waitForExistence(timeout:5))
        XCTAssertTrue(chinese.isSelected)
        capture("voiceLanguage")
        english.tap()
        XCTAssertTrue(english.isSelected)
        capture("voiceEnglish")
        chinese.tap()
        XCTAssertTrue(chinese.isSelected)
        let cancel = app.buttons["取消"]
        XCTAssertGreaterThanOrEqual(cancel.frame.width,43.99)
        XCTAssertGreaterThanOrEqual(cancel.frame.height,43.99)
        cancel.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.91)).tap()
        XCTAssertTrue(chinese.waitForNonExistence(timeout:5))
        XCTAssertEqual(composer.value as? String,"Draft 29")
        XCTAssertTrue(app.buttons["发送"].isEnabled)
        capture("voiceCancelled")
        mic.press(forDuration:0.8)
        XCTAssertTrue(english.waitForExistence(timeout:5))
        capture("voiceMenu")
        chinese.tap()
        XCTAssertTrue(chinese.waitForNonExistence(timeout:5))
        XCTAssertEqual(composer.value as? String,"Draft 29")
    }

    @MainActor
    private func selectLastSlide(_ app: XCUIApplication, total: Int) {
        let canvas = app.webViews.firstMatch
        let current = app.buttons["第 2 页"]
        XCTAssertTrue(current.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertTrue(current.isSelected)
        let last = app.buttons["第 \(total) 页"]
        for _ in 0..<5 where !last.exists || !last.isHittable {
            let start = canvas.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.8))
                .withOffset(CGVector(dx:22,dy:0))
            start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:0,dy:-canvas.frame.height * 0.6)))
        }
        XCTAssertTrue(last.isHittable)
        last.tap()
        XCTAssertTrue(last.wait(for:\.isSelected,toEqual:true,timeout:4))
        capture("turnDeckIndexLast")
    }

    @MainActor
    func testDocumentDraft() throws {
        let env = ProcessInfo.processInfo.environment
        let file = env["AT_IOS_LOCAL_DOCUMENT"] ?? env["AT_IOS_LOCAL_PDF"]
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && file != nil,
                          "Requires a local three-page document or a long presentation in the simulator Files picker. No send.")
        continueAfterFailure = false
        let name = try XCTUnwrap(file)
        XCTAssertFalse(name.isEmpty)
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:12))
        assistant.tap()
        let caption = app.textFields["chat.composer"]
        XCTAssertTrue(caption.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["发送"].isEnabled)
        app.buttons["添加附件"].tap()
        app.buttons["选择文件"].tap()
        let picked = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout:8))
        capture("draftFiles")
        picked.tap()
        let preview = app.buttons["draft.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout:8))
        XCTAssertTrue(preview.label.contains(name))
        let remove = app.buttons["移除"]
        for button in [preview,remove] {
            XCTAssertGreaterThanOrEqual(button.frame.width,44)
            XCTAssertGreaterThanOrEqual(button.frame.height,44)
        }
        if let pages = env["AT_IOS_DRAFT_SLIDE_COUNT"] {
            let total = try XCTUnwrap(Int(pages))
            let device = XCUIDevice.shared
            addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
            preview.tap()
            XCTAssertTrue(app.staticTexts["1 / " + pages].waitForExistence(timeout:10))
            app.buttons["下一页"].tap()
            XCTAssertTrue(app.staticTexts["2 / " + pages].waitForExistence(timeout:4))
            device.orientation = .landscapeLeft
            let canvas = app.webViews.firstMatch
            XCTAssertTrue(app.staticTexts["待发送附件"].waitForExistence(timeout:4))
            XCTAssertGreaterThan(canvas.frame.height,app.frame.height * 0.72)
            capture("turnDeckIndexStart")
            selectLastSlide(app,total:total)
            device.orientation = .portrait
            XCTAssertTrue(app.staticTexts[pages + " / " + pages].waitForExistence(timeout:5))
            XCTAssertFalse(app.buttons["下一页"].isEnabled)
            device.orientation = .landscapeLeft
            let last = app.buttons["第 \(total) 页"]
            XCTAssertTrue(last.wait(for:\.isHittable,toEqual:true,timeout:5))
            XCTAssertTrue(last.isSelected)
            capture("turnDeckIndexRotated")
            device.orientation = .portrait
            edgeBack(app)
            XCTAssertTrue(remove.wait(for:\.isHittable,toEqual:true,timeout:5))
            remove.tap()
            XCTAssertTrue(preview.waitForNonExistence(timeout:5))
            XCTAssertFalse(app.buttons["发送"].isEnabled)
            return
        }
        caption.tap()
        caption.typeText("Document draft")
        capture("draftCaption")
        preview.tap()
        XCTAssertTrue(app.staticTexts["待发送附件"].waitForExistence(timeout:6))
        XCTAssertTrue(app.staticTexts["1 / 3"].waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["发送"].exists)
        XCTAssertFalse(app.buttons["上一页"].isEnabled)
        app.buttons["下一页"].tap()
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout:4))
        capture("draftPage")
        app.buttons["放大"].tap()
        app.buttons["适合页面"].tap()
        app.buttons["下一页"].tap()
        XCTAssertTrue(app.staticTexts["3 / 3"].waitForExistence(timeout:4))
        XCTAssertFalse(app.buttons["下一页"].isEnabled)
        app.buttons["上一页"].tap()
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout:4))
        edgeBack(app)
        XCTAssertTrue(preview.waitForExistence(timeout:6))
        XCTAssertEqual(caption.value as? String,"Document draft")
        XCTAssertTrue(preview.label.contains(name))
        capture("draftBack")
        remove.coordinate(withNormalizedOffset:CGVector(dx:0.08,dy:0.5)).tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout:5))
        XCTAssertEqual(caption.value as? String,"Document draft")
        XCTAssertTrue(app.buttons["发送"].isEnabled)
        caption.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap()
        caption.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:"Document draft".count))
        XCTAssertFalse(app.buttons["发送"].isEnabled)
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testPasteDraft() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_PASTE_DRAFT"] == "1",
                          "Requires a signed-in isolated simulator with one test PNG copied from another app.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:20))
        assistant.tap()
        let caption = app.textFields["chat.composer"]
        XCTAssertTrue(caption.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["发送"].isEnabled)
        caption.tap()
        caption.typeText("Paste check")
        let preview = app.buttons["draft.preview"]
        let paste = app.buttons["粘贴图片"]
        app.buttons["添加附件"].tap()
        XCTAssertTrue(paste.waitForExistence(timeout:5) && paste.isEnabled)
        capture("menu")
        paste.tap()
        XCTAssertTrue(preview.waitForExistence(timeout:6) && preview.label.contains(".png"))
        XCTAssertEqual(caption.value as? String,"Paste check")
        capture("draft")
        preview.tap()
        XCTAssertTrue(app.staticTexts["待发送附件"].waitForExistence(timeout:6))
        XCTAssertTrue(app.images.firstMatch.waitForExistence(timeout:6))
        capture("preview")
        edgeBack(app)
        app.buttons["移除"].tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout:4))
        XCTAssertEqual(caption.value as? String,"Paste check")
        capture("removed")
    }
    #endif

    @MainActor
    func testPhotoDraft() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_PHOTO_DRAFT"] == "1",
                          "Requires a signed-in simulator with sample photos. Opens the assistant without sending.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let assistant = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Teami")).firstMatch
        XCTAssertTrue(app.buttons["助手"].waitForExistence(timeout:15))
        app.buttons["助手"].tap()
        XCTAssertTrue(assistant.waitForExistence(timeout:15))
        assistant.tap()
        let caption = app.textFields["chat.composer"]
        XCTAssertTrue(caption.waitForExistence(timeout:8))
        let attach = app.buttons["添加附件"]
        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout:8))
        XCTAssertFalse(send.isEnabled)
        func photos(replacing: Bool) {
            attach.tap()
            let picker = app.buttons["选择照片"]
            XCTAssertTrue(picker.waitForExistence(timeout:5))
            if replacing { XCTAssertFalse(app.buttons["粘贴图片"].isEnabled) }
            if !replacing { capture("attachmentMenu") }
            picker.tap()
        }
        photos(replacing:false)
        let grid = app.images.matching(NSPredicate(format:"label BEGINSWITH %@", "照片, ")).firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout:8))
        capture("photoPicker")
        let cell = grid.frame
        XCTAssertTrue(app.frame.contains(cell))
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:cell.midX,dy:cell.midY)).tap()
        let remove = app.buttons["移除"]
        XCTAssertTrue(remove.waitForExistence(timeout:8))
        XCTAssertTrue(send.isEnabled)
        let image = app.buttons["draft.preview"]
        XCTAssertTrue(image.waitForExistence(timeout:5) && image.label.contains("照片."))
        let filename = image.label
        caption.tap()
        caption.typeText("Photo draft")
        capture("photoCaption")
        image.tap()
        XCTAssertTrue(app.staticTexts["待发送附件"].waitForExistence(timeout:6))
        XCTAssertFalse(app.buttons["发送"].exists)
        let rendered = app.images.firstMatch
        XCTAssertTrue(rendered.waitForExistence(timeout:8))
        XCTAssertGreaterThan(rendered.frame.width,app.frame.width / 2)
        XCTAssertGreaterThan(rendered.frame.height,100)
        capture("photoPreview")
        edgeBack(app)
        XCTAssertTrue(image.waitForExistence(timeout:5))
        XCTAssertEqual(caption.value as? String,"Photo draft")
        photos(replacing:true)
        XCTAssertTrue(grid.waitForExistence(timeout:8))
        app.buttons["取消"].tap()
        XCTAssertTrue(remove.waitForExistence(timeout:5))
        XCTAssertEqual(caption.value as? String,"Photo draft")
        edgeBack(app)
        XCTAssertTrue(assistant.waitForExistence(timeout:5))
        assistant.tap()
        XCTAssertTrue(remove.waitForExistence(timeout:8))
        XCTAssertEqual(caption.value as? String,"Photo draft")
        XCTAssertEqual(image.label,filename)
        capture("photoRestored")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout:5))
        XCTAssertEqual(caption.value as? String,"Photo draft")
        XCTAssertTrue(send.isEnabled)
    }

    @MainActor
    func testBoardViewRestoration() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_BOARD_TEAM"] != nil && env["AT_IOS_BOARD_SEARCH"] != nil,
                          "Requires a team with standalone tasks and an existing task in another team.")
        let team = try XCTUnwrap(env["AT_IOS_BOARD_TEAM"])
        let query = try XCTUnwrap(env["AT_IOS_BOARD_SEARCH"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:10))
        app.buttons["工作台"].tap()
        app.buttons["board.search.open"].tap()
        let search = app.textFields["board.search"]
        let view = app.buttons["board.view"]
        let project = app.buttons["board.project"]
        let order = app.buttons["board.order"]
        XCTAssertTrue(search.waitForExistence(timeout:10))
        search.tap()
        search.typeText(query)
        let result = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",query)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:8))
        view.tap()
        app.buttons["按项目"].tap()
        XCTAssertTrue(project.waitForExistence(timeout:5))
        XCTAssertNotEqual(search.value as? String,query)
        order.tap()
        app.buttons["按名称"].tap()
        XCTAssertTrue(order.wait(for:\.label,toEqual:"按名称",timeout:5))
        capture("projects")
        project.tap()
        let name = "独立任务 · " + team
        app.buttons[name].firstMatch.tap()
        XCTAssertTrue(project.wait(for:\.label,toEqual:name,timeout:5))
        XCTAssertFalse(result.exists)
        capture("projectTeam")
        view.tap()
        app.buttons["按状态"].tap()
        XCTAssertTrue(result.waitForExistence(timeout:5))
        XCTAssertEqual(search.value as? String,query)
        view.tap()
        app.buttons["按项目"].tap()
        XCTAssertTrue(project.wait(for:\.label,toEqual:name,timeout:5))
        app.buttons["助手"].tap()
        app.buttons["工作台"].tap()
        XCTAssertTrue(project.wait(for:\.label,toEqual:name,timeout:5))
        XCTAssertEqual(order.label,"按名称")
        capture("projectBack")
    }

    @MainActor
    func testColdConnectionRetry() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_COLD_RETRY"] == "1",
                          "Requires a signed-in device with first Matrix and profile requests interrupted.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["正在重新连接"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["正在连接…"].exists)
        XCTAssertFalse(app.buttons["部分数据暂不可用"].exists)
        let retry = app.buttons["立即重试"]
        XCTAssertTrue(retry.wait(for:\.isEnabled,toEqual:true,timeout:6))
        XCTAssertGreaterThanOrEqual(retry.frame.height + 0.001,44)
        capture("coldOffline")
        retry.tap()
        app.buttons["助手"].tap()
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:9))
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(app.buttons["账号与连接"].exists)
        capture("coldRecovered")
    }

    @MainActor
    func testPriorAttempts() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_ATTEMPT_TASK"] != nil, "Requires a completed task with replaced executions.")
        continueAfterFailure = false
        let title = try XCTUnwrap(env["AT_IOS_ATTEMPT_TASK"])
        let counts = try XCTUnwrap(env["AT_IOS_ATTEMPT_FILES"]).components(separatedBy:",")
        let progress = try XCTUnwrap(env["AT_IOS_ACTIVE_COUNT"])
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let completed = app.staticTexts["子任务 · \(progress) / \(progress)"]
        XCTAssertTrue(completed.waitForExistence(timeout:10))
        app.buttons["事件"].tap()
        let toggle = app.buttons["历史执行 · \(counts.count)"]
        XCTAssertTrue(toggle.waitForExistence(timeout:10))
        toggle.tap()
        let links = app.buttons.matching(identifier:"attempt.link")
        XCTAssertTrue(links.firstMatch.waitForExistence(timeout:5))
        XCTAssertEqual(links.count,counts.count)
        capture("previous")
        var ids = Set<String>()
        for (index, count) in counts.enumerated() {
            let link = links.element(boundBy:index)
            if !link.isHittable { app.swipeUp(velocity:.slow) }
            link.tap()
            XCTAssertTrue(app.staticTexts["历史执行"].waitForExistence(timeout:6))
            let id = app.staticTexts["attempt.id"]
            XCTAssertTrue(id.waitForExistence(timeout:6))
            XCTAssertTrue(ids.insert(id.label).inserted)
            XCTAssertTrue(app.staticTexts["验收未通过 · 阻塞"].waitForExistence(timeout:6))
            let files = app.staticTexts["节点产物 · " + count]
            for _ in 0..<5 where !files.isHittable { app.swipeUp(velocity:.slow) }
            XCTAssertTrue(files.waitForExistence(timeout:5))
            capture("prior\(index)")
            if index == counts.count - 1, let name = env["AT_IOS_PRIOR_MARKDOWN"] {
                let file = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
                for _ in 0..<4 where !file.isHittable { app.swipeUp(velocity:.slow) }
                XCTAssertTrue(file.waitForExistence(timeout:5))
                file.tap()
                XCTAssertTrue(app.buttons["源码"].waitForExistence(timeout:8))
                capture("priorFile")
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(files.waitForExistence(timeout:6))
            }
            app.buttons["完成"].tap()
            XCTAssertTrue(links.firstMatch.waitForExistence(timeout:6))
        }
        app.buttons["概要"].tap()
        XCTAssertTrue(completed.waitForExistence(timeout:6))
        capture("active")
    }

    @MainActor
    func testTaskToolbar() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TASK_TOOLBAR"] != nil,
                          "Requires an archivable task with a room and an origin message.")
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let title = try XCTUnwrap(env["AT_IOS_TASK_TOOLBAR"])
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let source = app.buttons["进入来源会话并定位来源消息"]
        let more = app.buttons["更多任务操作"]
        let room = app.buttons["进入任务房间"]
        XCTAssertTrue(source.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertTrue(more.wait(for:\.isHittable,toEqual:true,timeout:6))
        capture("turnOverview")
        let events = app.buttons["事件"]
        for action in [room,source,more] {
            XCTAssertTrue(action.isHittable)
            XCTAssertGreaterThanOrEqual(action.frame.width,43.99)
            XCTAssertGreaterThanOrEqual(action.frame.height,43.99)
            XCTAssertFalse(app.navigationBars.buttons[action.label].exists)
            if env["AT_IOS_AX_SIZE"] == nil {
                XCTAssertEqual(action.frame.midY,events.frame.midY,accuracy:1)
                XCTAssertGreaterThanOrEqual(action.frame.minX,events.frame.maxX)
                XCTAssertEqual(action.frame.width,44,accuracy:0.01)
            }
        }
        XCTAssertLessThanOrEqual(room.frame.maxX,source.frame.minX + 0.1)
        XCTAssertLessThanOrEqual(source.frame.maxX,more.frame.minX + 0.1)
        XCTAssertFalse(app.scrollViews.buttons["归档"].exists)
        XCTAssertFalse(app.scrollViews.buttons["取消任务"].exists)
        more.tap()
        XCTAssertTrue(app.buttons["归档"].waitForExistence(timeout:4))
        capture("turnActions")
        if app.buttons["取消任务"].exists {
            app.buttons["取消任务"].tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.textFields.firstMatch.waitForExistence(timeout:4))
            XCTAssertFalse(alert.buttons["确认取消"].isEnabled)
            alert.buttons["返回"].tap()
            more.tap()
        }
        app.buttons["归档"].tap()
        XCTAssertTrue(app.alerts.buttons["确认归档"].waitForExistence(timeout:4))
        app.alerts.buttons["返回"].tap()
        app.buttons["拓扑"].tap()
        XCTAssertTrue(more.isHittable)
        source.tap()
        XCTAssertTrue(app.buttons["会话上下文"].waitForExistence(timeout:10))
        edgeBack(app)
        XCTAssertTrue(source.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(app.buttons["拓扑"].isSelected)
    }

    @MainActor
    func testGroupProgressClearsVoiceDock() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TASK_ROOM"] != nil)
        let title = try XCTUnwrap(env["AT_IOS_TASK_ROOM"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let room = app.buttons["进入任务房间"]
        XCTAssertTrue(room.waitForExistence(timeout:10))
        room.tap()
        XCTAssertTrue(app.buttons["会话上下文"].waitForExistence(timeout:10))
        let dock = app.buttons["navigation.voice"].firstMatch
        if !dock.waitForExistence(timeout:2) { app.buttons["navigation.tools"].firstMatch.tap() }
        XCTAssertTrue(dock.waitForExistence(timeout:4))
        let process = app.buttons["chat.process"].firstMatch
        XCTAssertTrue(process.waitForExistence(timeout:10))
        XCTAssertLessThanOrEqual(process.frame.maxX,dock.frame.minX)
        capture("group-progress")
    }

    @MainActor
    func testTaskRoomAtTop() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TASK_ROOM"] != nil,
                          "Requires a long task with a joined collaboration room.")
        continueAfterFailure = false
        let title = try XCTUnwrap(env["AT_IOS_TASK_ROOM"])
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        XCTAssertTrue(app.staticTexts["任务结果"].waitForExistence(timeout:12))
        let room = app.buttons["进入任务房间"]
        XCTAssertTrue(room.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertFalse(app.navigationBars.buttons["进入任务房间"].exists)
        capture("turnTaskTop")
        let top = room.frame.midY
        app.swipeUp()
        for tab in ["概要","拓扑","事件"] {
            if tab != "概要" { app.buttons[tab].tap() }
            XCTAssertTrue(app.buttons[tab].isSelected)
            XCTAssertTrue(room.isHittable)
            XCTAssertEqual(room.frame.midY,top,accuracy:2)
        }
        room.tap()
        XCTAssertTrue(app.buttons["会话上下文"].waitForExistence(timeout:10))
        capture("turnRoom")
        edgeBack(app)
        XCTAssertTrue(room.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertTrue(app.buttons["事件"].isSelected)
        capture("turnTaskReturn")
    }

    @MainActor
    func testTaskEventsWithUnavailableTrace() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_EVENT_COUNT"] != nil,
                          "Requires a multi-node task on a Controller without observability configured.")
        continueAfterFailure = false
        let title = try XCTUnwrap(env["AT_IOS_EVENT_TASK"])
        let count = try XCTUnwrap(env["AT_IOS_EVENT_COUNT"])
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let tab = app.buttons["事件"]
        XCTAssertTrue(tab.waitForExistence(timeout:8))
        tab.tap()
        let events = app.staticTexts["任务事件 · " + count]
        XCTAssertTrue(events.waitForExistence(timeout:15))
        XCTAssertFalse(app.buttons["重试节点事件"].exists)
        capture("timeline")
        let failure = app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "配置可观测性")).firstMatch
        for label in ["查看 Trace","重试 Trace"] {
            let button = app.buttons[label]
            XCTAssertTrue(button.wait(for:\.isHittable,toEqual:true,timeout:6))
            XCTAssertGreaterThanOrEqual(button.frame.height + 0.001,44)
            button.tap()
            XCTAssertTrue(failure.waitForExistence(timeout:10))
            XCTAssertTrue(app.buttons["重试 Trace"].waitForExistence(timeout:5))
            XCTAssertTrue(events.exists)
        }
        capture("traceRetry")
        let close = app.buttons["收起 Trace"]
        XCTAssertTrue(close.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertGreaterThanOrEqual(close.frame.height,43.99)
        XCTAssertFalse(close.frame.intersects(app.buttons["重试 Trace"].frame))
        close.tap()
        XCTAssertTrue(failure.waitForNonExistence(timeout:5))
        XCTAssertTrue(app.buttons["查看 Trace"].exists)
        XCTAssertTrue(events.exists)
        capture("traceClosed")
        let node = app.buttons.matching(identifier:"event.node").firstMatch
        for _ in 0..<3 where !node.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(node.wait(for:\.isHittable,toEqual:true,timeout:5))
        capture("eventLink")
        node.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:6))
        capture("eventNode")
        app.buttons["完成"].tap()
        XCTAssertTrue(events.waitForExistence(timeout:6))
    }

    @MainActor
    func testPinchTaskGraph() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_GRAPH_TASK"] != nil,
                          "Requires a task with a dependency graph in the signed-in account.")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let title = try XCTUnwrap(env["AT_IOS_GRAPH_TASK"])
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let tab = app.buttons["拓扑"]
        XCTAssertTrue(tab.waitForExistence(timeout:8))
        tab.tap()
        let graph = app.scrollViews["task.topology"]
        XCTAssertTrue(graph.waitForExistence(timeout:10))
        let label = app.staticTexts["拓扑缩放比例"]
        func percent() throws -> Int {
            let value = try XCTUnwrap(label.value as? String)
            return try XCTUnwrap(Int(value.replacingOccurrences(of:"%",with:"")))
        }
        let start = try percent()
        capture("graphFit")
        graph.pinch(withScale:1.6,velocity:1.2)
        let enlarged = try percent()
        XCTAssertGreaterThan(enlarged,start)
        capture("graphPinch")
        XCTAssertFalse(app.staticTexts["节点详情"].exists)
        graph.pinch(withScale:0.65,velocity:-1.2)
        XCTAssertLessThan(try percent(),enlarged)
        capture("graphShrink")
        XCTAssertFalse(app.staticTexts["节点详情"].exists)
        app.buttons["适配拓扑"].tap()
        XCTAssertEqual(try percent(),start)
        XCTAssertTrue(app.staticTexts["节点列表"].exists)
        let first = graph.buttons.firstMatch
        first.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:5))
        capture("graphTap")
        app.buttons["完成"].tap()
        XCTAssertTrue(first.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertTrue(first.isSelected)
        let shrink = app.buttons["缩小拓扑"]
        for _ in 0..<3 where shrink.isEnabled { shrink.tap() }
        capture("graphMinimum")
        let frame = first.frame
        print("Minimum zoom \(try percent())%, first node \(frame)")
        first.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0))
            .withOffset(CGVector(dx:0,dy:2)).tap()
        XCTAssertTrue(app.buttons["子任务概要"].waitForExistence(timeout:5))
        XCTAssertGreaterThanOrEqual(frame.height,43.99)
        XCTAssertGreaterThanOrEqual(frame.width,43.99)
    }

    @MainActor
    func testNodeOutputScopes() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_GRAPH_TASK"] != nil && env["AT_IOS_NODE_FILE"] != nil && env["AT_IOS_NODE_TOTAL"] != nil,
                          "Requires an existing graph, a Markdown output and the independently checked total.")
        let title = try XCTUnwrap(env["AT_IOS_GRAPH_TASK"])
        let filename = try XCTUnwrap(env["AT_IOS_NODE_FILE"])
        let total = try XCTUnwrap(env["AT_IOS_NODE_TOTAL"])
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        continueAfterFailure = false
        app.launch()
        func button(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format:"label CONTAINS %@",name)).firstMatch
        }
        func reveal(_ row: XCUIElement) {
            for _ in 0..<8 where !row.isHittable { app.swipeUp(velocity:.slow) }
            XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:5))
        }
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        XCTAssertTrue(button(title).waitForExistence(timeout:10))
        button(title).tap()
        XCTAssertTrue(app.buttons["拓扑"].waitForExistence(timeout:8))
        app.buttons["拓扑"].tap()
        let diagram = app.scrollViews["task.topology"]
        XCTAssertTrue(diagram.waitForExistence(timeout:10))
        let first = diagram.buttons.firstMatch
        reveal(first)
        first.tap()
        let summary = app.buttons["子任务概要"]
        let outputs = app.buttons["节点产物"]
        XCTAssertTrue(summary.waitForExistence(timeout:8))
        XCTAssertTrue(summary.isSelected)
        XCTAssertGreaterThanOrEqual(outputs.frame.height,44)
        capture("summary")
        outputs.tap()
        let scope = app.buttons["node.scope"]
        XCTAssertTrue(scope.waitForExistence(timeout:5))
        let initial = scope.label
        XCTAssertNotEqual(initial,"全部节点")
        let count = app.staticTexts.matching(NSPredicate(format:"label ENDSWITH ' 个文件'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout:8))
        capture("single")
        app.buttons["查看全部"].tap()
        XCTAssertTrue(count.wait(for:\.label,toEqual:total + " 个文件",timeout:10))
        XCTAssertEqual(scope.label,"全部节点")
        capture("all")
        let row = button(filename)
        reveal(row)
        let y = row.frame.midY
        row.tap()
        XCTAssertTrue(app.buttons["源码"].waitForExistence(timeout:10))
        capture("preview")
        let source = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH '节点 / '")).firstMatch
        let bytes = app.staticTexts["preview.bytes"]
        XCTAssertTrue(source.exists && bytes.exists)
        let titleFrame = source.frame
        let sizeFrame = bytes.frame
        XCTAssertTrue(sizeFrame.minY >= titleFrame.maxY || sizeFrame.minX >= titleFrame.maxX + 8,
                      "The node title needs a clear gap or its own line above the file size.")
        edgeBack(app)
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual(scope.label,"全部节点")
        XCTAssertEqual(row.frame.midY,y,accuracy:2)
        capture("back")
        scope.tap()
        let option = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'node.source.' AND label BEGINSWITH %@",initial)).firstMatch
        XCTAssertTrue(option.wait(for:\.isHittable,toEqual:true,timeout:5))
        option.tap()
        XCTAssertTrue(scope.wait(for:\.label,toEqual:initial,timeout:5))
        summary.tap()
        XCTAssertTrue(summary.isSelected)
        app.buttons["完成"].tap()
        XCTAssertTrue(diagram.waitForExistence(timeout:6))
        capture("returnGraph")
    }

    @MainActor
    func testInboxAcrossTabs() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TEAM"] != nil,
                          "Requires a signed-in account with a joined team.")
        continueAfterFailure = false
        let team = try XCTUnwrap(env["AT_IOS_TEAM"])
        let app = XCUIApplication()
        app.launch()
        app.buttons["助手"].tap()
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:15))
        let panel = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "待处理与提醒")).firstMatch
        func checkPanel(_ name: String) {
            XCTAssertTrue(panel.waitForExistence(timeout:5))
            panel.tap()
            XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:5))
            capture(name)
            app.buttons["关闭"].tap()
        }
        checkPanel("inboxAssistants")
        app.buttons["团队"].tap()
        let row = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",team)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:8))
        checkPanel("inboxTeams")
        XCTAssertTrue(row.isHittable)
        row.tap()
        XCTAssertTrue(app.staticTexts["团队群聊"].waitForExistence(timeout:5))
        capture("inboxTeamRooms")
        edgeBack(app)
        XCTAssertTrue(row.waitForExistence(timeout:5))
        app.buttons["工作台"].tap()
        XCTAssertTrue(app.buttons["board.view"].waitForExistence(timeout:5))
        panel.tap()
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:5))
        capture("inboxBoard")
        app.buttons["关闭"].tap()
        app.buttons["助手"].tap()
        XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:5))
        if let digest = env["AT_IOS_DIGEST"], !digest.isEmpty {
            // Opt-in only. Going to the end marks the source room read.
            XCTAssertTrue(panel.waitForExistence(timeout:5))
            panel.tap()
            let item = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",digest + " · ")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout:5))
            let title = item.label
            item.tap()
            let latest = app.buttons["↓ 回到最新"]
            XCTAssertTrue(latest.waitForExistence(timeout:10))
            capture("digestTarget")
            latest.tap()
            XCTAssertTrue(latest.waitForNonExistence(timeout:5))
            edgeBack(app)
            XCTAssertTrue(app.staticTexts["AgentTeams 平台助手"].waitForExistence(timeout:5))
            if panel.exists && !item.exists { panel.tap() }
            let original = app.buttons.matching(NSPredicate(format:"label == %@",title)).firstMatch
            XCTAssertTrue(original.waitForNonExistence(timeout:5))
            capture("digestRead")
        }
    }

    @MainActor
    func testUnreadReminderDraft() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AT_IOS_REMINDER_DRAFT"] == "1",
                          "Requires an unread assistant reminder. Does not send or jump to latest.")
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = ProcessInfo.processInfo.environment["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        let panel = app.buttons.matching(NSPredicate(format:"label BEGINSWITH '待处理与提醒'")).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout:12))
        panel.tap()
        let prefix = "inbox.reminder/"
        let entry = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@",prefix)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:6))
        let event = String(entry.identifier.dropFirst(prefix.count))
        XCTAssertTrue(event.hasPrefix("$"))
        capture("unread")
        entry.tap()
        let latest = app.buttons["↓ 回到最新"]
        XCTAssertTrue(latest.waitForExistence(timeout:10))
        let timestamp = app.staticTexts["chat.time." + event]
        XCTAssertTrue(timestamp.wait(for:\.isHittable,toEqual:true,timeout:6))
        capture("target")
        timestamp.press(forDuration:0.8)
        let reply = app.buttons["引用回复"]
        XCTAssertTrue(reply.waitForExistence(timeout:5))
        reply.tap()
        let context = app.staticTexts["chat.draft.context." + event]
        XCTAssertTrue(context.waitForExistence(timeout:6))
        XCTAssertFalse(context.label.isEmpty || context.label.contains("尚未加载"))
        let field = app.textFields["chat.composer"]
        field.tap()
        field.typeText("Keep 32")
        XCTAssertTrue(timestamp.wait(for:\.isHittable,toEqual:true,timeout:5))
        XCTAssertLessThan(timestamp.frame.maxY,context.frame.minY)
        let send = app.buttons["发送"]
        XCTAssertTrue(send.isHittable)
        XCTAssertGreaterThanOrEqual(send.frame.height,43.99)
        XCTAssertGreaterThanOrEqual(send.frame.width,43.99)
        capture("reply")
        app.buttons["取消"].tap()
        XCTAssertTrue(context.waitForNonExistence(timeout:5))
        XCTAssertEqual(field.value as? String,"Keep 32")
        XCTAssertTrue(latest.exists)
        capture("cancel")
        edgeBack(app)
        XCTAssertTrue(panel.waitForExistence(timeout:5))
        if !app.buttons[prefix + event].exists { panel.tap() }
        XCTAssertTrue(app.buttons[prefix + event].waitForExistence(timeout:5))
        capture("unreadBack")
    }

    @MainActor
    func testReturnToLatestAboveComposer() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_ROOM"] != nil,
                          "Requires a signed-in assistant room with scrollable history.")
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        let app = XCUIApplication()
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let timeline = app.scrollViews.firstMatch
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(composer.waitForExistence(timeout:10))
        let latest = app.buttons.matching(NSPredicate(format:"label IN %@",["回到最新","新消息"])).firstMatch
        for _ in 0..<3 where !latest.isHittable { timeline.swipeDown(velocity:.fast) }
        XCTAssertTrue(latest.isHittable)
        XCTAssertLessThan(latest.frame.maxY,composer.frame.minY)
        XCTAssertLessThan(composer.frame.minY - latest.frame.maxY,80)
        XCTAssertGreaterThan(latest.frame.midX,timeline.frame.midX)
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout:5))
    }

    @MainActor
    func testProcessDisclosureKeepsPosition() throws {
        try checkProcessDisclosure(collapsed:true)
    }

    @MainActor
    func testProcessDisclosureWithOpenRail() throws {
        try checkProcessDisclosure(collapsed:false)
    }

    @MainActor
    private func checkProcessDisclosure(collapsed:Bool) throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_ROOM"] != nil,
                          "Requires a signed-in assistant room with a recent collapsed tool process.")
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        let app = XCUIApplication()
        app.launchArguments += ["-navigation.toolsCollapsed", collapsed ? "YES" : "NO"]
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let timeline = app.scrollViews["chat.timeline"]
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        XCTAssertTrue(composer.waitForExistence(timeout:10))
        let latest = app.buttons.matching(NSPredicate(format:"label IN %@",["回到最新","新消息"])).firstMatch
        if latest.exists && latest.isHittable { latest.tap() }
        XCTAssertTrue(app.buttons[collapsed ? "展开右侧工具栏" : "收起右侧工具栏"].waitForExistence(timeout:3))
        let processes = timeline.buttons.matching(identifier:"chat.process")
        func bottomProcess() -> XCUIElement? {
            processes.allElementsBoundByIndex.filter { $0.isHittable }.max { $0.frame.minY < $1.frame.minY }
        }
        if bottomProcess() == nil { timeline.swipeDown(velocity:.slow) }
        let button = try XCTUnwrap(bottomProcess())
        let label = button.label
        let header = timeline.buttons.matching(NSPredicate(format:"identifier == 'chat.process' AND label == %@",label)).firstMatch
        let initial = header.frame
        let stamps = timeline.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.'"))
        let stamp = try XCTUnwrap(stamps.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.maxY < initial.minY }.last)
        let previous = timeline.staticTexts[stamp.identifier]
        let baseline = previous.frame
        let listWidth = timeline.frame.width
        XCTAssertEqual(initial.minX,12,accuracy:1)
        print("INITIAL",initial,baseline,timeline.frame)
        func checkPosition(_ origin: CGFloat) {
            XCTAssertTrue(header.isHittable)
            Thread.sleep(forTimeInterval:0.6)
            print("HEADER",header.frame,previous.frame,timeline.frame)
            XCTAssertEqual(timeline.frame.width,listWidth,accuracy:1)
            XCTAssertEqual(header.frame.minX,initial.minX,accuracy:1)
            XCTAssertEqual(header.frame.width,initial.width,accuracy:1)
            XCTAssertEqual(previous.frame.minX,baseline.minX,accuracy:1)
            XCTAssertEqual(previous.frame.minY,baseline.minY,accuracy:2)
            XCTAssertEqual(header.frame.minY,origin,accuracy:2)
        }
        let origin = header.frame.minY
        for _ in 0..<2 {
            header.tap()
            checkPosition(origin)
            let steps = timeline.scrollViews["chat.process.steps"]
            XCTAssertTrue(steps.waitForExistence(timeout:3))
            let detail = steps.buttons.matching(identifier:"chat.tool").firstMatch
            XCTAssertTrue(detail.isHittable)
            detail.tap()
            XCTAssertEqual(detail.value as? String,"已展开")
            checkPosition(origin)
            detail.tap()
            XCTAssertEqual(detail.value as? String,"已折叠")
            checkPosition(origin)
            header.tap()
            XCTAssertEqual(header.value as? String,"已折叠")
            checkPosition(origin)
        }
    }

    @MainActor
    func testTaskRoomScroll() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TASK_TOOLBAR"] != nil)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-navigation.toolsCollapsed","YES"]
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        let title = try XCTUnwrap(env["AT_IOS_TASK_TOOLBAR"])
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:10))
        task.tap()
        let room = app.buttons["进入任务房间"]
        XCTAssertTrue(room.waitForExistence(timeout:10))
        room.tap()
        let timeline = app.scrollViews["chat.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        Thread.sleep(forTimeInterval:1)
        let latest = app.buttons.matching(NSPredicate(format:"label IN %@",["回到最新","新消息"])).firstMatch
        if latest.exists && latest.isHittable { latest.tap() }
        func drag(_ dy: CGFloat) {
            let point = app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:dy > 0 ? 0.3 : 0.72))
            point.press(forDuration:0.08,thenDragTo:point.withOffset(CGVector(dx:0,dy:dy)),withVelocity:420,thenHoldForDuration:0.3)
        }
        for _ in 0..<2 { drag(300) }
        for _ in 0..<3 {
            let texts = timeline.staticTexts.allElementsBoundByIndex.lazy.filter { $0.frame.intersects(CGRect(x:20,y:385,width:300,height:200)) }
            let item = try XCTUnwrap(texts.first)
            let label = item.label
            let y = item.frame.minY
            drag(-156)
            let same = timeline.staticTexts.matching(NSPredicate(format:"label == %@",label)).firstMatch
            XCTAssertTrue(same.exists)
            let end = same.frame.minY
            // UIKit consumes the first few points before the pan begins.
            XCTAssertEqual(end-y,-146,accuracy:14)
            Thread.sleep(forTimeInterval:0.45)
            XCTAssertEqual(same.frame.minY,end,accuracy:2)
        }
        XCTAssertTrue(latest.isHittable)
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout:4))
    }

    @MainActor
    func testManualReturnKeepsLatestReply() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_ROOM"] != nil,
                          "Requires a signed-in assistant room with a recent text reply.")
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        let app = XCUIApplication()
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let timeline = app.scrollViews["chat.timeline"]
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        XCTAssertTrue(composer.waitForExistence(timeout:10))
        let latest = app.buttons.matching(NSPredicate(format:"label IN %@",["回到最新","新消息"])).firstMatch
        if latest.isHittable { latest.tap() }
        let stamps = timeline.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.'"))
        XCTAssertTrue(stamps.firstMatch.waitForExistence(timeout:5))
        let stamp = try XCTUnwrap(stamps.allElementsBoundByIndex.filter { $0.isHittable }.max { $0.frame.midY < $1.frame.midY })
        let original = timeline.staticTexts[stamp.identifier]
        for _ in 0..<2 {
            timeline.swipeDown(velocity:.fast)
            XCTAssertTrue(latest.waitForExistence(timeout:3))
            for _ in 0..<5 {
                if !latest.exists { break }
                timeline.swipeUp(velocity:.fast)
            }
            XCTAssertTrue(latest.waitForNonExistence(timeout:4))
            XCTAssertTrue(original.isHittable)
            let end = original.frame.midY
            // Let delayed page restores and the entire reveal animation finish.
            Thread.sleep(forTimeInterval:1.3)
            XCTAssertTrue(original.isHittable)
            XCTAssertEqual(original.frame.midY,end,accuracy:4)
            XCTAssertLessThan(original.frame.midY,composer.frame.minY)
        }
    }

    @MainActor
    func testTypingKeepsLatestMessageVisible() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_HISTORY_ROOM"] != nil,
                          "Requires a signed-in assistant room with a recent text reply.")
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        let app = XCUIApplication()
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        let timeline = app.scrollViews["chat.timeline"]
        let composer = app.textFields["chat.composer"]
        XCTAssertTrue(timeline.waitForExistence(timeout:10))
        XCTAssertTrue(composer.waitForExistence(timeout:10))
        try XCTSkipUnless(["","输入消息…"].contains(composer.value as? String ?? ""), "Keep the existing draft")
        let latest = app.buttons.matching(NSPredicate(format:"label IN %@",["回到最新","新消息"])).firstMatch
        if latest.isHittable { latest.tap() }
        let stamps = timeline.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.'"))
        XCTAssertTrue(stamps.firstMatch.waitForExistence(timeout:5))
        let stamp = try XCTUnwrap(stamps.allElementsBoundByIndex.filter { $0.isHittable }.max { $0.frame.midY < $1.frame.midY })
        let original = timeline.staticTexts[stamp.identifier]
        composer.tap()
        for chunk in ["a", "bc", "def"] {
            composer.typeText(chunk)
            XCTAssertTrue(original.isHittable, "The visible reply disappeared while editing")
            XCTAssertLessThanOrEqual(original.frame.midY,composer.frame.minY)
        }
        composer.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:6))
        XCTAssertTrue(original.isHittable)
    }

    @MainActor
    func testHistoryReadingPosition() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_HISTORY_ROOM"] != nil && env["AT_IOS_LIVE_UI"] == "1",
                          "Requires an already read assistant room with several pages of history.")
        let name = try XCTUnwrap(env["AT_IOS_HISTORY_ROOM"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        let room = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name + "、")).firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15))
        room.tap()
        XCTAssertTrue(app.buttons["搜索会话"].waitForExistence(timeout:10))
        let timeline = app.scrollViews["chat.timeline"]
        XCTAssertTrue(timeline.waitForExistence(timeout:8))
        let timestamps = timeline.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH 'chat.time.' OR identifier BEGINSWITH 'chat.process.time.'"))
        XCTAssertTrue(timeline.isHittable)
        func loaded() throws -> Int {
            let value = try XCTUnwrap(timeline.value as? String)
            return try XCTUnwrap(Int(value.filter(\.isNumber)))
        }
        var count = try loaded()
        XCTAssertGreaterThan(count, 0)
        capture("historyOpened")
        let pages = Int(env["AT_IOS_HISTORY_PAGES"] ?? "") ?? 4
        for page in 1...pages {
            for _ in 0..<20 {
                timeline.swipeDown(velocity:.fast)
                XCTAssertFalse(app.buttons["加载更早消息"].exists)
                if try loaded() > count { break }
            }
            let next = try loaded()
            XCTAssertGreaterThan(next,count)
            let hint = app.staticTexts["下拉查看更早消息"]
            capture("historyAfter\(page)")
            XCTAssertFalse(hint.exists && hint.isHittable, "Jumped to the beginning of the older page")
            // A long answer can leave its timestamp below the screen.
            let marker = try XCTUnwrap(timestamps.allElementsBoundByIndex.first(where: { $0.isHittable }) ??
                timeline.buttons.matching(identifier:"chat.process").allElementsBoundByIndex.first(where: { $0.isHittable }))
            let before = marker.frame.minY
            let label = marker.label
            XCTAssertTrue(marker.isHittable)
            XCTAssertEqual(try loaded(),next)
            XCTAssertEqual(marker.label,label)
            let after = marker.frame.minY
            print("Page \(page) rows \(count) → \(next), anchor \(before) → \(after)")
            XCTAssertEqual(before,after,accuracy:2)
            count = next
        }
        #if targetEnvironment(simulator)
        if env["AT_IOS_CACHE_ROUNDTRIP"] == "1" {
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(room.waitForExistence(timeout:8))
            app.terminate()
            app.launch()
            XCTAssertTrue(room.waitForExistence(timeout:15))
            room.tap()
            XCTAssertTrue(timestamps.firstMatch.waitForExistence(timeout:8))
            let restored = try loaded()
            print("Cached rows \(count) → \(restored)")
            XCTAssertEqual(restored,count)
            capture("cacheRestored")
            app.navigationBars.buttons.firstMatch.tap()
            app.buttons["账号与连接"].tap()
            app.buttons["account.clearMessages"].tap()
            capture("cacheConfirm")
            app.buttons["清除缓存"].tap()
            XCTAssertTrue(app.staticTexts["消息缓存已清除"].waitForExistence(timeout:8))
            app.buttons["完成"].tap()
            XCTAssertTrue(room.waitForExistence(timeout:15))
            room.tap()
            XCTAssertTrue(timestamps.firstMatch.waitForExistence(timeout:8))
            let fresh = try loaded()
            print("After clearing and sync \(restored) → \(fresh)")
            XCTAssertLessThan(fresh,restored)
            XCTAssertGreaterThan(fresh,0)
        }
        #endif
    }

    @MainActor
    func testArtifactExecutionOrigin() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_NODE_FILE"] != nil,"Requires a node artifact with previous executions.")
        let name = try XCTUnwrap(env["AT_IOS_NODE_FILE"])
        let title = try XCTUnwrap(env["AT_IOS_ATTEMPT_TASK"])
        let team = try XCTUnwrap(env["AT_IOS_ARTIFACT_TEAM"])
        let count = try XCTUnwrap(env["AT_IOS_ATTEMPT_COUNT"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        func button(_ text: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
        }
        func reveal(_ item: XCUIElement, limit: Int = 5) {
            for _ in 0..<limit where !item.isHittable { app.swipeUp(velocity:.slow) }
            XCTAssertTrue(item.wait(for:\.isHittable,toEqual:true,timeout:6))
        }
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        app.buttons["产物"].tap()
        let filter = app.buttons["文档"]
        XCTAssertTrue(filter.waitForExistence(timeout:8))
        filter.tap()
        let group = button("独立任务 · " + team)
        XCTAssertTrue(group.waitForExistence(timeout:10))
        group.tap()
        let task = button(title)
        XCTAssertTrue(task.waitForExistence(timeout:12))
        task.tap()
        let row = button(name)
        XCTAssertTrue(row.waitForExistence(timeout:10))
        reveal(row)
        let start = row.frame.midY
        capture("catalog")
        row.tap()
        let origin = app.buttons["artifact.origin"]
        XCTAssertTrue(origin.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["源码"].waitForExistence(timeout:8))
        XCTAssertGreaterThanOrEqual(origin.frame.height + 0.001,44)
        app.buttons["源码"].tap()
        app.swipeUp(velocity:.slow)
        XCTAssertTrue(app.buttons["源码"].isSelected)
        capture("fileOrigin")
        origin.tap()
        XCTAssertTrue(app.staticTexts["节点详情"].waitForExistence(timeout:10))
        let history = app.buttons["历史执行 · " + count]
        XCTAssertTrue(history.waitForExistence(timeout:8))
        app.buttons["节点产物"].tap()
        XCTAssertTrue(button(name).waitForExistence(timeout:8))
        app.buttons["子任务概要"].tap()
        XCTAssertTrue(history.waitForExistence(timeout:8))
        capture("currentNode")
        for label in ["节点说明","执行结果"] {
            let control = app.buttons[label]
            XCTAssertTrue(control.waitForExistence(timeout:6))
            XCTAssertGreaterThanOrEqual(control.frame.height + 0.001,44,label)
        }
        history.tap()
        let prior = app.buttons.matching(identifier:"attempt.link").firstMatch
        XCTAssertTrue(prior.waitForExistence(timeout:5))
        prior.tap()
        let full = app.buttons["展开验收意见"]
        XCTAssertTrue(full.waitForExistence(timeout:8))
        let id = app.staticTexts["attempt.id"].label
        for control in [full,app.buttons["原执行结果"],button("执行事件 · ")] {
            XCTAssertGreaterThanOrEqual(control.frame.height + 0.001,44,control.label)
        }
        full.tap()
        let less = app.buttons["收起"]
        reveal(less)
        capture("fullReview")
        less.tap()
        let events = button("执行事件 · ")
        reveal(events)
        events.tap()
        XCTAssertTrue(app.staticTexts["提交结果"].waitForExistence(timeout:5))
        capture("nodeHistory")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(prior.waitForExistence(timeout:6))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.scrollViews["task.topology"].waitForExistence(timeout:6))
        capture("focused")
        app.buttons["事件"].tap()
        let link = app.buttons.matching(NSPredicate(format:"identifier == %@ AND label CONTAINS %@", "event.attempt",String(id.prefix(13)))).firstMatch
        reveal(link,limit:12)
        let position = link.frame.midY
        capture("eventOrigin")
        link.tap()
        XCTAssertTrue(app.staticTexts["attempt.id"].waitForExistence(timeout:6))
        XCTAssertEqual(app.staticTexts["attempt.id"].label,id)
        capture("sameAttempt")
        app.buttons["完成"].tap()
        XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:6))
        XCTAssertEqual(link.frame.midY,position,accuracy:2)
        edgeBack(app)
        XCTAssertTrue(origin.waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["源码"].isSelected)
        capture("returnPreview")
        edgeBack(app)
        XCTAssertTrue(row.waitForExistence(timeout:8))
        XCTAssertEqual(row.frame.midY,start,accuracy:2)
        XCTAssertEqual(filter.label,"文档")
        capture("returnCatalog")
        if let result = env["AT_IOS_ROOT_FILE"] {
            button(result).tap()
            XCTAssertTrue(origin.waitForExistence(timeout:8))
            XCTAssertTrue(app.buttons["源码"].waitForExistence(timeout:8))
            capture("rootOrigin")
            origin.tap()
            XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout:8))
            XCTAssertTrue(app.staticTexts["任务结果"].waitForExistence(timeout:8))
            XCTAssertFalse(app.staticTexts["节点详情"].exists)
            capture("rootOverview")
            edgeBack(app)
            XCTAssertTrue(origin.waitForExistence(timeout:6))
            edgeBack(app)
            XCTAssertTrue(row.waitForExistence(timeout:6))
            XCTAssertEqual(filter.label,"文档")
        }
    }

    @MainActor
    func testArtifactHierarchy() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_ARTIFACT_TEAM"] != nil && env["AT_IOS_ARTIFACT_HTML"] != nil,
                          "Requires a signed-in team with a published HTML file in its standalone tasks.")
        let team = try XCTUnwrap(env["AT_IOS_ARTIFACT_TEAM"])
        let file = try XCTUnwrap(env["AT_IOS_ARTIFACT_HTML"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
        app.buttons["工作台"].tap()
        app.buttons["产物"].tap()
        let options = app.buttons["artifacts.options"]
        let kind = app.buttons["文档"]
        XCTAssertTrue(options.waitForExistence(timeout:8))
        let title = "独立任务 · " + team
        let project = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout:10))
        capture("artifactRoot")
        options.tap()
        app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "团队 · ")).firstMatch.tap()
        app.buttons[team].firstMatch.tap()
        kind.tap()
        options.tap()
        app.buttons["按名称"].tap()
        XCTAssertTrue(project.waitForExistence(timeout:10))
        project.tap()
        let task = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "个文件")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout:15))
        capture("artifactTasks")
        task.tap()
        let row = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",file)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10))
        capture("artifactFiles")
        row.tap()
        XCTAssertTrue(app.buttons["下载或分享"].waitForExistence(timeout:12))
        if env["AT_IOS_EXPECT_NODE_LINK"] == "1" {
            let origin = app.buttons["artifact.origin"]
            XCTAssertTrue(origin.waitForExistence(timeout:5))
            XCTAssertTrue(origin.label.hasPrefix("节点 / "))
            XCTAssertGreaterThanOrEqual(origin.frame.height + 0.001,44)
            XCTAssertTrue(origin.isHittable)
        }
        capture("artifactHTML")
        edgeBack(app)
        XCTAssertTrue(row.waitForExistence(timeout:8))
        XCTAssertTrue((options.value as? String)?.contains(team) == true)
        XCTAssertTrue(kind.isSelected)
        XCTAssertTrue((options.value as? String)?.contains("按名称") == true)
        app.buttons["文件"].tap()
        app.buttons["产物"].tap()
        XCTAssertTrue(row.waitForExistence(timeout:12))
        XCTAssertTrue((options.value as? String)?.contains("按名称") == true)
        capture("artifactBack")
        app.buttons["artifacts.location"].tap()
        app.buttons[title].tap()
        XCTAssertTrue(task.waitForExistence(timeout:8))
        app.buttons["artifacts.location"].tap()
        app.buttons["全部产物"].tap()
        XCTAssertTrue(project.waitForExistence(timeout:8))
        XCTAssertFalse(row.exists)
    }

    @MainActor
    func testWorkspaceImageEdgeBack() throws {
        let env = ProcessInfo.processInfo.environment
        let team = env["AT_IOS_TEAM_IMAGE"] == nil ? nil : env["AT_IOS_TEAM"]
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && (team != nil || env["AT_IOS_PERSONAL_IMAGE"] != nil),
                          "Requires a previously saved personal or team image.")
        continueAfterFailure = false
        let file = try XCTUnwrap(env[team == nil ? "AT_IOS_PERSONAL_IMAGE" : "AT_IOS_TEAM_IMAGE"])
        XCTAssertFalse(file.isEmpty)
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:10))
        app.buttons["工作台"].tap()
        app.buttons["文件"].tap()
        if let team {
            XCTAssertTrue(app.buttons["个人文件"].waitForExistence(timeout:5))
            app.buttons["团队文件"].tap()
            if app.buttons[team].firstMatch.waitForExistence(timeout:1) { app.buttons[team].firstMatch.tap() }
        }
        let search = app.textFields["搜索文件名或路径"]
        XCTAssertTrue(search.waitForExistence(timeout:5))
        search.tap()
        search.typeText(file)
        let result = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",file)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:10))
        let title = result.label
        result.tap()
        let share = app.buttons["下载或分享"]
        XCTAssertTrue(share.wait(for:\.isHittable,toEqual:true,timeout:10))
        XCTAssertGreaterThanOrEqual(share.frame.height,44)
        XCTAssertFalse(app.buttons["重试"].exists)
        if let team {
            XCTAssertTrue(app.staticTexts[team + " / 聊天附件"].exists)
            XCTAssertFalse(app.buttons["保存到文件区"].exists)
        }
        capture("workImage")
        edgeBack(app)
        XCTAssertTrue(result.waitForExistence(timeout:5))
        XCTAssertTrue(result.isHittable)
        XCTAssertEqual(result.label,title)
        XCTAssertEqual(search.value as? String,file)
        capture("workBack")
    }

    @MainActor
    func testLiveConversationProgress() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_PROGRESS"] == "1","Requires a running task in the selected assistant.")
        let title = try XCTUnwrap(env["AT_IOS_RUNNING_TITLE"])
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        try openAssistant(app,name:env["AT_IOS_RUNNING_CHAT"] ?? "Teami",throughReminder:false)
        let toggle = app.buttons["chat.tools"]
        let tasks = app.buttons["chat.tasks"]
        let done = app.buttons["完成"]
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
        func openTasks() {
            tasks.tap()
            XCTAssertTrue(app.staticTexts["会话任务"].waitForExistence(timeout:6))
            XCTAssertTrue(card.waitForExistence(timeout:10))
        }
        XCTAssertTrue(toggle.waitForExistence(timeout:12))
        if !tasks.exists { toggle.tap() }
        openTasks()
        let initial = card.label
        capture("turnBeforeProgress")
        done.tap()
        toggle.tap()
        let badge = app.buttons.matching(NSPredicate(format:"identifier == 'chat.tools' AND value == '任务有新进展'")).firstMatch
        XCTAssertFalse(badge.exists)
        if !badge.waitForExistence(timeout:180) {
            capture("turnNoProgressDot")
            toggle.tap()
            openTasks()
            capture("turnProgressRecheck")
            if card.label == initial { throw XCTSkip("The selected task did not visibly change within 180 seconds.") }
            XCTFail("The visible task progress changed without an accessible badge.")
            return
        }
        capture("turnProgressDot")
        toggle.tap()
        let taskBadge = app.buttons.matching(NSPredicate(format:"identifier == 'chat.tasks' AND value == '任务有新进展'")).firstMatch
        XCTAssertTrue(taskBadge.waitForExistence(timeout:4))
        app.buttons["chat.files"].tap()
        XCTAssertTrue(app.staticTexts["会话文件"].waitForExistence(timeout:6))
        done.tap()
        XCTAssertTrue(taskBadge.waitForExistence(timeout:4))
        capture("turnProgressAfterFiles")
        openTasks()
        capture("turnAfterProgress")
        XCTAssertNotEqual(initial,card.label)
        done.tap()
        XCTAssertTrue(tasks.wait(for:\.isHittable,toEqual:true,timeout:4))
        XCTAssertFalse(taskBadge.exists)
        toggle.tap()
        XCTAssertTrue(tasks.waitForNonExistence(timeout:4))
        XCTAssertFalse(badge.exists)
        capture("turnProgressRead")
    }

    @MainActor
    func testConversationShelf() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_SIDE_TASKS"] == "1","Requires an assistant with a delivered presentation.")
        let title = try XCTUnwrap(env["AT_IOS_TASK_SLIDES"])
        let file = try XCTUnwrap(env["AT_IOS_SLIDE_FILE"])
        let pages = try XCTUnwrap(env["AT_IOS_SLIDE_COUNT"])
        continueAfterFailure = false
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        try openAssistant(app,name:"Teami",throughReminder:false)
        let toggle = app.buttons["chat.tools"]
        let tasks = app.buttons["chat.tasks"]
        let files = app.buttons["chat.files"]
        XCTAssertTrue(toggle.waitForExistence(timeout:12))
        let voice = app.buttons["navigation.voice"]
        if tasks.exists { toggle.tap() }
        XCTAssertTrue(voice.waitForNonExistence(timeout:3))
        XCTAssertTrue(tasks.waitForNonExistence(timeout:3))
        XCTAssertFalse(files.exists)
        capture("turnCollapsed")
        let beforeDrag = toggle.frame.midY
        let grip = toggle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        grip.press(forDuration:0.1,thenDragTo:grip.withOffset(CGVector(dx:0,dy:100)))
        XCTAssertFalse(tasks.exists || files.exists)
        let y = toggle.frame.midY
        XCTAssertGreaterThan(y,beforeDrag + 60)
        toggle.tap()
        XCTAssertTrue(tasks.waitForExistence(timeout:3))
        for button in [toggle,voice,tasks,files] {
            XCTAssertGreaterThanOrEqual(button.frame.width,43.99)
            XCTAssertGreaterThanOrEqual(button.frame.height,43.99)
        }
        XCTAssertEqual(toggle.frame.midY,y,accuracy:1)
        toggle.tap()
        XCTAssertTrue(files.waitForNonExistence(timeout:3))
        XCTAssertFalse(tasks.exists)
        toggle.tap()
        XCTAssertTrue(tasks.waitForExistence(timeout:3))
        XCTAssertTrue(files.isHittable)
        capture("turnShelf")
        let visits = env["AT_IOS_REPEAT_TASK_RETURN"] == "1" ? 5 : 1
        for visit in 1...visits {
            tasks.tap()
            let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",title)).firstMatch
            let found = card.waitForExistence(timeout:8)
            if visit == 1 { capture("turnTasks") }
            XCTAssertTrue(found)
            card.tap()
            XCTAssertTrue(app.staticTexts["任务详情"].waitForExistence(timeout:6))
            let start = ProcessInfo.processInfo.systemUptime
            edgeBack(app)
            XCTAssertTrue(toggle.wait(for:\.isHittable,toEqual:true,timeout:6))
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            print("Task return",visit,"seconds including gesture",elapsed)
            XCTAssertLessThan(elapsed,8)
            if !files.exists { toggle.tap() }
            XCTAssertTrue(files.wait(for:\.isHittable,toEqual:true,timeout:6))
        }
        capture("turnReturned")
        files.tap()
        XCTAssertTrue(app.staticTexts["会话文件"].waitForExistence(timeout:5))
        if env["AT_IOS_AX_SIZE"]?.contains("Accessibility") == true {
            XCTAssertLessThan(app.staticTexts["会话文件"].frame.midY,app.frame.midY)
        }
        let row = app.buttons.matching(NSPredicate(format:"identifier == 'chat.file' AND label CONTAINS %@",file)).firstMatch
        let delivered = row.waitForExistence(timeout:10)
        capture("turnFiles")
        XCTAssertTrue(delivered)
        row.tap()
        XCTAssertTrue(app.staticTexts["1 / " + pages].waitForExistence(timeout:15))
        try checkPresentationPages(app,row:row,pages:pages,wide:false)
    }

    @MainActor
    private func checkPresentationPages(_ app: XCUIApplication, row: XCUIElement, pages: String, wide: Bool) throws {
        let env = ProcessInfo.processInfo.environment
        let next = app.buttons["下一页"], previous = app.buttons["上一页"]
        let rail = app.descendants(matching:.any)["slides.index"]
        if !wide { XCTAssertFalse(previous.isEnabled) }
        let allPages = env["AT_IOS_ALL_SLIDES"] == "1"
        let total = try XCTUnwrap(Int(pages))
        XCTAssertGreaterThanOrEqual(total,2)
        let firstNext = wide ? rail.frame : next.frame
        func select(_ number: Int, back: Bool = false) {
            if wide {
                rail.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:(CGFloat(number) - 0.5) / CGFloat(total))).tap()
                XCTAssertTrue(rail.wait(for:\.label,toEqual:"\(number) / " + pages,timeout:4))
            } else {
                let button = back ? previous : next
                XCTAssertTrue(button.isHittable)
                button.tap()
                XCTAssertTrue(app.staticTexts["\(number) / " + pages].waitForExistence(timeout:4))
            }
        }
        if wide {
            select(total)
            select(1)
        }
        if allPages { capture(wide ? "turnDeckLandscape1" : "turnSlide1") }
        for index in 2...(allPages ? total : 2) {
            select(index)
            if wide {
                capture("turnDeckLandscape\(index)")
                let frame = rail.frame
                XCTAssertEqual(firstNext.midX,frame.midX,accuracy:1,"Page \(index)")
                XCTAssertEqual(firstNext.midY,frame.midY,accuracy:1,"Page \(index)")
            } else {
                capture(index == 2 ? "turnFilePreview" : "turnSlide\(index)")
            }
            if env["AT_IOS_OVERLAP_PAGE"] == String(index) {
                let link = app.buttons["查看本页文字"]
                XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:4))
                link.tap()
                let text = app.staticTexts["slide.text"]
                XCTAssertTrue(text.waitForExistence(timeout:5))
                for word in try XCTUnwrap(env["AT_IOS_OVERLAP_WORDS"]).components(separatedBy:",") {
                    XCTAssertTrue(text.label.contains(word),word)
                }
                capture(wide ? "turnDeckWideText" : "turnSlideText")
                edgeBack(app)
                XCTAssertTrue(link.wait(for:\.isHittable,toEqual:true,timeout:5))
            }
        }
        if allPages {
            XCTAssertFalse(app.buttons["查看本页文字"].exists)
            if !wide {
                XCTAssertFalse(next.isEnabled)
                XCTAssertEqual(firstNext.midX,next.frame.midX,accuracy:1)
                XCTAssertEqual(firstNext.midY,next.frame.midY,accuracy:1)
            }
            select(total - 1,back:true)
            if wide {
                XCUIDevice.shared.orientation = .portrait
                XCTAssertTrue(app.staticTexts["\(total - 1) / " + pages].waitForExistence(timeout:4))
            }
            edgeBack(app)
            XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:6))
            if wide { capture("turnDeckReturned") }
        }
    }

    @MainActor
    func testTaskPresentation() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_TASK_SLIDES"] != nil,
                          "Requires a task with at least three PowerPoint slides.")
        let title = try XCTUnwrap(env["AT_IOS_TASK_SLIDES"])
        let file = try XCTUnwrap(env["AT_IOS_SLIDE_FILE"])
        let pages = try XCTUnwrap(env["AT_IOS_SLIDE_COUNT"])
        continueAfterFailure = false
        let rotate = env["AT_IOS_SLIDE_ROTATE"] == "1"
        if rotate {
            XCUIDevice.shared.orientation = .portrait
            addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        }
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] { app.launchArguments += ["-UIPreferredContentSizeCategoryName",size] }
        app.launch()
        func button(_ text: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format:"label CONTAINS %@",text)).firstMatch
        }
        let row = button(file)
        if let assistant = env["AT_IOS_SLIDE_CHAT"] {
            try openAssistant(app,name:assistant,throughReminder:false)
            let search = app.buttons["搜索会话"]
            XCTAssertTrue(search.wait(for:\.isEnabled,toEqual:true,timeout:12))
            if env["AT_IOS_SLIDE_SCROLL"] == "1" {
                for swipe in 0..<16 {
                    if row.exists && row.isHittable { break }
                    app.swipeDown(velocity:swipe < 4 ? .slow : .fast)
                    XCTAssertTrue(search.isHittable)
                    if swipe == 3 { capture("turnDeckHistory") }
                }
            } else {
                search.tap()
                let field = app.textFields["搜索本会话消息"]
                XCTAssertTrue(field.waitForExistence(timeout:5))
                field.typeText(file)
                let hit = app.scrollViews["search.results"].buttons.matching(NSPredicate(format:"label BEGINSWITH %@",file)).firstMatch
                XCTAssertTrue(hit.wait(for:\.isHittable,toEqual:true,timeout:12))
                hit.tap()
            }
            XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:12))
        } else {
            XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:12))
            app.buttons["工作台"].tap()
            if let team = env["AT_IOS_ARTIFACT_TEAM"] {
                app.buttons["产物"].tap()
                let group = button("独立任务 · " + team)
                XCTAssertTrue(group.waitForExistence(timeout:12))
                group.tap()
            }
            let task = button(title)
            XCTAssertTrue(task.waitForExistence(timeout:12))
            task.tap()
            XCTAssertTrue(row.waitForExistence(timeout:12))
            for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity:.slow) }
        }
        capture("turnDeckList")
        let fileY = row.frame.minY
        XCTAssertTrue(row.isHittable)
        row.tap()
        let first = app.staticTexts["1 / " + pages]
        let loaded = first.waitForExistence(timeout:15)
        capture("turnDeckFirst")
        XCTAssertTrue(loaded)
        app.buttons["下一页"].tap()
        XCTAssertTrue(app.staticTexts["2 / " + pages].waitForExistence(timeout:4))
        capture("turnDeckSecond")
        app.buttons["下一页"].tap()
        XCTAssertTrue(app.staticTexts["3 / " + pages].waitForExistence(timeout:4))
        capture("turnDeckThird")
        app.buttons["放大"].tap()
        capture("turnDeckZoom")
        app.buttons["上一页"].tap()
        XCTAssertTrue(app.staticTexts["2 / " + pages].waitForExistence(timeout:4))
        capture("turnDeckAfterZoom")
        if rotate {
            let device = XCUIDevice.shared
            func checkFit() {
                let canvas = app.webViews.firstMatch
                XCTAssertTrue(canvas.exists)
                let bounds = canvas.frame.insetBy(dx:-1,dy:-1)
                let frames = canvas.staticTexts.allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
                XCTAssertFalse(frames.isEmpty)
                for frame in frames {
                    XCTAssertTrue(bounds.contains(frame),"Slide text \(frame) extends outside \(bounds)")
                }
            }
            device.orientation = .landscapeLeft
            let rail = app.descendants(matching:.any)["slides.index"]
            XCTAssertTrue(rail.waitForExistence(timeout:5))
            XCTAssertLessThanOrEqual(rail.frame.width,44)
            let canvas = app.webViews.firstMatch
            XCTAssertGreaterThan(canvas.frame.height,app.frame.height * 0.72)
            XCTAssertGreaterThan(canvas.frame.width,app.frame.width * 0.74)
            capture("turnDeckWide")
            checkFit()
            if env["AT_IOS_ALL_SLIDES"] == "1" {
                try checkPresentationPages(app,row:row,pages:pages,wide:true)
                return
            }
            let total = try XCTUnwrap(Int(pages))
            let second = rail.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:1.5 / CGFloat(total)))
            let third = rail.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:2.5 / CGFloat(total)))
            third.tap()
            XCTAssertTrue(rail.wait(for:\.label,toEqual:"3 / " + pages,timeout:4))
            capture("turnDeckWideNext")
            checkFit()
            third.press(forDuration:0.2,thenDragTo:second)
            XCTAssertTrue(rail.wait(for:\.label,toEqual:"2 / " + pages,timeout:4))
            app.buttons["文件操作"].tap()
            XCTAssertTrue(app.buttons["下载或分享"].wait(for:\.isHittable,toEqual:true,timeout:5))
            capture("turnDeckActions")
            if env["AT_IOS_SLIDE_INDEX_SCROLL"] == "1" {
                selectLastSlide(app,total:total)
                let last = app.buttons["第 \(total) 页"]
                app.buttons["文件操作"].tap()
                XCTAssertTrue(rail.wait(for:\.label,toEqual:"\(total) / " + pages,timeout:4))
                app.buttons["文件操作"].tap()
                XCTAssertTrue(last.wait(for:\.isHittable,toEqual:true,timeout:4))
                capture("turnDeckIndexReopened")
                app.buttons["文件操作"].tap()
                XCTAssertTrue(rail.waitForExistence(timeout:4))
                second.tap()
                XCTAssertTrue(rail.wait(for:\.label,toEqual:"2 / " + pages,timeout:4))
            } else {
                app.buttons["文件操作"].tap()
            }
            device.orientation = .portrait
            XCTAssertLessThan(app.frame.width,app.frame.height)
        }
        app.buttons["适合页面"].tap()
        capture("turnDeckFit")
        if env["AT_IOS_SLIDE_SHARE"] == "1" {
            app.buttons["下载或分享"].tap()
            XCTAssertTrue(app.images["activityImageView"].firstMatch.waitForExistence(timeout:8))
            capture("turnDeckShare")
            if env["AT_IOS_SLIDE_SAVE_LOCAL"] == "1" {
                #if targetEnvironment(simulator)
                let activity = app.cells["保存到“文件”"]
                XCTAssertTrue(activity.wait(for:\.isHittable,toEqual:true,timeout:5))
                activity.tap()
                let local = app.otherElements.matching(
                    NSPredicate(format:"identifier BEGINSWITH %@", "DOC.browsingRoot Source: com.apple.FileProvider.LocalStorage,")).firstMatch
                XCTAssertTrue(local.waitForExistence(timeout:6))
                capture("turnDeckLocal")
                let save = local.buttons["保存"]
                XCTAssertTrue(save.wait(for:\.isHittable,toEqual:true,timeout:5))
                save.tap()
                XCTAssertTrue(local.waitForNonExistence(timeout:8))
                capture("turnDeckSaved")
                #else
                throw XCTSkip("Local export runs only on the simulator.")
                #endif
            } else {
                app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.1)).tap()
            }
            XCTAssertTrue(app.buttons["上一页"].wait(for:\.isHittable,toEqual:true,timeout:5))
        }
        app.buttons["上一页"].tap()
        XCTAssertTrue(first.waitForExistence(timeout:4))
        edgeBack(app)
        XCTAssertTrue(row.wait(for:\.isHittable,toEqual:true,timeout:6))
        if rotate && env["AT_IOS_SLIDE_CHAT"] != nil {
            capture("turnDeckReturned")
            XCTAssertEqual(row.frame.minY,fileY,accuracy:3)
        }
    }

    @MainActor
    func testWorkspaceDocumentPages() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["AT_IOS_LIVE_UI"] == "1" && env["AT_IOS_DOC_NAME"] != nil,
                          "Requires a three-page PDF or PowerPoint in personal files.")
        continueAfterFailure = false
        let file = try XCTUnwrap(env["AT_IOS_DOC_NAME"])
        XCTAssertFalse(file.isEmpty)
        let app = XCUIApplication()
        if let size = env["AT_IOS_AX_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName",size]
        }
        app.launch()
        XCTAssertTrue(app.buttons["工作台"].waitForExistence(timeout:10))
        app.buttons["工作台"].tap()
        app.buttons["文件"].tap()
        let search = app.textFields["搜索文件名或路径"]
        XCTAssertTrue(search.waitForExistence(timeout:5))
        search.tap()
        search.typeText(file)
        let result = app.buttons.matching(NSPredicate(format:"label CONTAINS %@",file)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout:10))
        let title = result.label
        XCTAssertTrue(result.isHittable)
        capture("docSearch")
        result.tap()
        XCTAssertTrue(app.buttons["下载或分享"].wait(for:\.isHittable,toEqual:true,timeout:10))
        let next = app.buttons["下一页"], back = app.buttons["上一页"]
        XCTAssertTrue(next.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["1 / 3"].exists)
        XCTAssertFalse(back.isEnabled)
        for name in ["上一页","下一页","缩小","适合页面","放大"] {
            let button = app.buttons[name]
            XCTAssertTrue(app.frame.contains(button.frame),name)
            XCTAssertGreaterThanOrEqual(button.frame.width,44,name)
            XCTAssertGreaterThanOrEqual(button.frame.height,44,name)
        }
        capture("docFirst")
        next.tap()
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout:4))
        app.buttons["放大"].tap()
        capture("docZoom")
        app.buttons["适合页面"].tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["3 / 3"].waitForExistence(timeout:4))
        XCTAssertFalse(next.isEnabled)
        capture("docLast")
        back.tap()
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout:4))
        edgeBack(app)
        XCTAssertTrue(result.waitForExistence(timeout:5))
        XCTAssertTrue(result.isHittable)
        XCTAssertEqual(result.label,title)
        XCTAssertEqual(search.value as? String,file)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout:3))
        capture("docBack")
    }

    private func tapComposer(_ app: XCUIApplication, offset: CGFloat) {
        let field = app.textFields["chat.composer"]
        let mention = app.buttons["提及成员"]
        let controls = (mention.exists ? mention : app.buttons["chat.context"]).frame
        // The native multi-line editor occupies only part of the 44 pt input row.
        let centerY = abs(field.frame.midY - controls.midY) < 22 ? controls.midY : field.frame.midY
        field.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
            .withOffset(CGVector(dx:0,dy:centerY - field.frame.midY + offset)).tap()
    }

    @MainActor
    private func edgeBack(_ app: XCUIApplication) {
        let left = app.coordinate(withNormalizedOffset:CGVector(dx:0.005,dy:0.55))
        let right = app.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.55))
        left.press(forDuration:0.05,thenDragTo:right)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
