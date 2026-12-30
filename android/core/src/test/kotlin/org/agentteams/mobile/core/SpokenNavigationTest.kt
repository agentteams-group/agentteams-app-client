package org.agentteams.mobile.core

import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class SpokenNavigationTest {
    @Test fun opensTeami() {
        assertEquals(NavigationAction("open_assistant", "Teami"), localNavigation("打开 Teami"))
    }

    @Test fun globalSearchPreservesIdentifiers() {
        for (term in listOf("q132-device81", "Report_01.txt", "release 1.3.2")) {
            assertEquals(NavigationAction("locate", term, "all_messages"), localNavigation("请帮我全局搜索 $term。"))
        }
        assertNull(localNavigation("全局搜索abc然后发送"))
        for (prefix in listOf("跨会话搜", "跨会话搜索", "搜索所有会话里的", "搜全部消息")) {
            assertEquals("a-b", localNavigation(prefix + "a-b")?.target)
        }
        assertNull(localNavigation("搜索所有会话里的abc然后删除"))
    }

    @Test fun offlineShortcutSeparatesSleepFromDisconnection() {
        val online = Assistant("A", "Running")
        val sleeping = Assistant("B", "Sleeping")
        assertEquals("暂无离线助手", offlineAssistantSummary(listOf(online)))
        assertEquals("暂无离线助手。休眠中：B", offlineAssistantSummary(listOf(sleeping)))
        assertEquals("离线助手：D、E。休眠中：B、C", offlineAssistantSummary(listOf(online, sleeping,
            Assistant("C", "Running", state = "Sleeping"), Assistant("D", "Running", state = "Stopped"),
            Assistant("E", "Failed"))))
    }

    @Test fun draftOnlyCommands() {
        assertNull(voiceDraftContent("把输入框的边框改成圆角"))
        assertEquals("Hello, 明天见！", voiceDraftContent("请帮我在助手输入框里填入：Hello, 明天见！"))
        assertEquals("收到", voiceDraftContent("把收到写到输入框里"))
        assertEquals("", voiceDraftContent("填入"))
        assertEquals("", voiceDraftContent("这条不要发送"))
        assertNull(voiceDraftContent("请整理会议记录"))
    }

    @Test fun naturalShortcuts() {
        val samples = mapOf(
            "退回去" to "back",
            "请帮我回到主会话吧" to "main_chat",
            "最近创建的任务" to "recent_task",
            "看看今天完成的任务" to "today_completed",
            "帮我打开研发团队的任务" to "team_tasks",
            "查看官网项目" to "project_tasks",
            "看看执行失败的任务" to "failed",
            "去看下一个审批" to "next_approval",
            "第一条未读消息" to "first_unread",
            "前往根目录" to "root_folder",
            "查看最新的产物" to "latest_artifact",
            "打开最近文件" to "recent_file",
            "切换到状态视图" to "by_status",
            "打开最新回复" to "latest_reply",
            "回到刚才的页面" to "back",
            "前往发送队列" to "queue",
            "清空筛选" to "reset_board",
            "查看哪些助手不在线" to "offline",
            "下一个问题" to "next_question"
        )
        for ((words, scope) in samples) assertEquals(scope, localNavigation(words)?.scope, words)
        assertNull(localNavigation("不要打开研发团队的任务"))
        assertNull(localNavigation("打开昨天的任务然后发送"))
    }

    @Test fun pageCommands() {
        val pages = mapOf(
            "首页" to "home", "主页" to "home", "助手首页" to "assistants",
            "团队" to "teams", "工作台" to "workbench", "我的文件" to "files",
            "账号与连接" to "account", "待办" to "inbox", "待审批" to "approvals",
            "助手提醒" to "reminders", "未读消息" to "unread", "已归档会话" to "archived_chats",
            "已归档任务" to "archived_tasks", "最近会话" to "recent_chat", "会话上下文" to "chat_context",
            "待回答" to "questions", "发送失败的消息" to "failed_messages", "会话列表" to "chat_topics",
            "提醒设置" to "reminder_settings"
        )
        for ((name, target) in pages) {
            for (verb in listOf("跳到", "打开", "前往", "返回", "切换到")) {
                assertEquals(NavigationAction("open_page", target), localNavigation(verb + name), verb + name)
            }
        }
        assertEquals("home", localNavigation("麻烦你帮我打开一下首 页吧！")?.target)
        assertEquals("home", localNavigation("带我去手页！")?.target)
        assertEquals("recent_chat", localNavigation("继续对话")?.target)
        for (phrase in listOf("不要打开首页", "首页改版任务", "打开首页并发送报告", "搜索首页", "归档会话", "删除已归档会话")) assertNull(localNavigation(phrase), phrase)
    }

    @Test fun titleIsNotATaskId() {
        assertEquals("南湖市井", spokenTask("请帮我打开南湖市井的任务。"))
        assertNull(spokenTask("打开当前任务"))
        assertNull(spokenTask("关闭南湖市井的任务"))
        assertEquals("open_task_board", localNavigation("请帮我打开任务看板")?.action)
        assertEquals("files", localNavigation("打开文件")?.target)
        assertEquals("open_task_board", localNavigation("打开任务")?.action)
    }

    @Test fun ambiguousChoicesNeedClarification() {
        val titles = listOf("南湖市井春季", "南湖市井秋季")
        assertNull(spokenChoice("南湖市井", titles))
        assertEquals(1, spokenChoice("第二个", titles))
        assertEquals(0, spokenChoice("春季", titles))
        assertNull(spokenChoice("第三个", titles))
    }
}
