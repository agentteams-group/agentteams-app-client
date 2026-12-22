package org.agentteams.mobile.core

import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class SpokenNavigationTest {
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
