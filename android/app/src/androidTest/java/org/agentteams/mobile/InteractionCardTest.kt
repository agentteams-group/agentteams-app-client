package org.agentteams.mobile

import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.agentteams.mobile.core.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class InteractionCardTest {
    @get:Rule val compose = createComposeRule()

    @Test fun questionRetryKeepsTheTransactionAndOnlySendsCompleteResponses() {
        val request = QuestionRequest("question", "room", "event", "@bot:s", listOf(
            HumanQuestion("framework", "选择平台", listOf("a" to "Android", "b" to "iOS"), true),
            HumanQuestion("note", "填写说明", emptyList(), false)
        ), null)
        val attempts = mutableListOf<String>()
        var result by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                QuestionCard(request, "@me:s", false, result) { selected, text, txn ->
                    assertEquals(setOf("a", "b"), selected["framework"])
                    assertEquals("QA", text["note"])
                    attempts.add(txn)
                    if (attempts.size > 1) result = "已提交，等待运行时确认"
                    attempts.size > 1
                }
            }
        }
        compose.onNodeWithText("Android").performClick()
        compose.onNodeWithText("iOS").performClick()
        compose.onNodeWithText("提交答复").assertIsNotEnabled()
        compose.onNodeWithText("输入回答").performTextInput("QA")
        compose.onNodeWithText("提交答复").performClick()
        compose.onNodeWithText("重试答复").performClick()
        compose.onNodeWithText("已提交，等待运行时确认").assertExists()
        compose.onNodeWithText("Android").assertIsNotEnabled()
        compose.runOnIdle {
            assertEquals(2, attempts.size)
            assertEquals(attempts[0], attempts[1])
        }
    }

    @Test fun approvalExpiresEvenWithTheDialogOpenAndReceiptTakesPrecedence() {
        val approval = Approval("room", "event", "@bot:s", "codex", "r", "context", "read", "file.md",
            System.currentTimeMillis() + 30_000, true)
        var receipt by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                ApprovalCard(approval, false, requestStatus(receipt, approval.expiresAt, false, true)) { _, _ ->
                    error("An expired request must not be submitted")
                }
            }
        }
        compose.onNodeWithText("查看工具参数").performClick()
        compose.onNodeWithText("file.md").assertExists()
        compose.onNodeWithText("允许本次").performClick()
        compose.onNodeWithText("批准本次").assertExists()
        compose.mainClock.advanceTimeBy(31_000, ignoreFrameDuration = true)
        compose.onNodeWithText("批准本次").assertDoesNotExist()
        compose.onNodeWithText("已超时").assertExists()
        compose.runOnIdle { receipt = "cancelled" }
        compose.onNodeWithText("已取消").assertExists()
    }

    @Test fun rejectionWaitsForRuntimeReceipt() {
        val approval = Approval("room", "event", "@bot:s", "codex", "r", "context", "read", "", null, true)
        var sent by mutableStateOf(false)
        var receipt by mutableStateOf<String?>(null)
        compose.setContent {
            AppTheme {
                ApprovalCard(approval, false, requestStatus(receipt, null, sent, true)) { approved, _ ->
                    assertFalse(approved)
                    sent = true
                    true
                }
            }
        }
        compose.onNodeWithText("拒绝").performClick()
        compose.onNodeWithText("拒绝本次").performClick()
        compose.onNodeWithText("已提交，等待运行时确认").assertExists()
        compose.onNodeWithText("已拒绝").assertDoesNotExist()
        compose.runOnIdle { receipt = "rejected" }
        compose.onNodeWithText("已拒绝").assertExists()
        compose.onNodeWithText("允许本次").assertDoesNotExist()
    }
}
