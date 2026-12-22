package org.agentteams.mobile

import kotlin.test.*
import org.agentteams.mobile.core.*

class TopicAccessTest {
    private val main = "!main:s"
    private val topic = AssistantTopic("example","Release","!topic:s",1)
    private val admin = AppState(
        session = AccountSession("https://s","https://s","test","@me:s"),
        profile = Profile("me",1),
        managers = listOf(Assistant("default",matrixUserID="@bot:s",roomID=main)),
        matrix = MatrixState(rooms = listOf(main,topic.roomId).associateWith { ChatRoom(it) }),
        topics = mapOf(main to listOf(topic)),
        knownPrivateRooms = setOf(main,topic.roomId)
    )

    @Test fun managerTopicFollowsCurrentParentAccess() {
        assertEquals(main,admin.topicParent(topic.roomId))
        assertEquals("@bot:s",admin.managerInput(topic.roomId)?.manager)
        assertEquals(listOf(main),admin.assistantRooms.map { it.id })
        for (state in listOf(admin.copy(profile = Profile("me",2)),admin.updatePrivateDirectories(managers = emptyList()),
            admin.copy(topics = mapOf(main to listOf(topic.copy(archivedAt = 10)))), admin.copy(topics = emptyMap()))) {
            assertFalse(state.canAccessRoom(topic.roomId))
            assertNull(state.managerInput(topic.roomId))
        }
    }
}
