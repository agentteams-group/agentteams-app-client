package org.agentteams.mobile.core

import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class ChatWebLinkTest {
    @Test fun onlyExternalPagesAndExactDoiHosts() {
        for (url in listOf("file:///tmp/x", "javascript:alert(1)", "https://name:pass@example.org", "https://matrix.to/#/!room:host", "mailto:x@example.org")) {
            assertNull(ChatWebLink.parse(url))
        }
        assertNull(ChatWebLink.parse("https://doi.org.example/10.1037/a0023956")!!.doi)
        assertEquals("10.1037/a0023956", ChatWebLink.parse("https://dx.doi.org/10.1037/a0023956?a#b")?.doi)
        assertEquals("10.1126/science.1152408", ChatWebLink.parse("https://doi.org/10.1126/science.1152408")?.doi)
    }
}
