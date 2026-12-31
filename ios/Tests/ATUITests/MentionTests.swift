import Foundation
import Testing
@testable import ATCore
@testable import ATUI

struct MentionTests {
    @Test(arguments:["@manager:s","@teami:s"])
    func teamiMentionRetainsIdentityWhenEditing(_ id: String) {
        var chat = room
        chat.members[id] = "Manager"
        chat = chat.displayingTeami(id)
        let message = ChatMessage(id:"$edit",sender:"@me:s",timestamp:1,body:"@Teami hi",
            content:["m.mentions":.object(["user_ids":.array([.string(id)])])])
        var draft = Draft()
        draft.beginEditing(message,in:chat,user:"@me:s")
        #expect(draft.text == "@Teami hi")
        #expect(draft.targets == [id])
        let mentions = MessageMentions(members:chat.members,explicit:[id])
        #expect(String(mentions.render(AttributedString(id)).characters) == "@Teami")
    }

    @Test func inlineNamesHideTheServerButKeepTheExactMember() throws {
        var chat = room
        let id = "@debate-pro:matrix-local.agentteams.io:18080"
        chat.members[id] = "debate-pro"
        let mentions = MessageMentions(members:chat.members,explicit:[])
        let text = mentions.render(AttributedString("请看，\(id) 前置 @bot，@lee:a 和 @lee:b"))
        #expect(String(text.characters) == "请看，@debate-pro 前置 @Agent，@Lee 和 @Lee")
        #expect(text.runs.compactMap { $0.link.flatMap(mentions.member)?.id } == [id,"@bot:s","@lee:a","@lee:b"])
    }

    @Test func onlyUnambiguousMentionsOutsideCodeLinksAndEmailAreStyled() throws {
        let mentions = MessageMentions(members:room.members,explicit:[])
        let source = try AttributedString(markdown:"a@bot:s @lee @bot:someone `@bot:s` [@bot:s](https://example.org) **@bot:s**")
        let text = mentions.render(source)
        #expect(String(text.characters) == "a@bot:s @lee @bot:someone @bot:s @bot:s @Agent")
        #expect(text.runs.compactMap { $0.link.flatMap(mentions.member)?.id } == ["@bot:s"])
        #expect(text.runs.contains { $0.link?.host == "example.org" })
        let explicit = MessageMentions(members:room.members,explicit:["@lee:b"])
        #expect(explicit.render(AttributedString("@lee")).runs.first?.link.flatMap(explicit.member)?.id == "@lee:b")
        #expect(explicit.missing(in:"收到，@Lee。").isEmpty)
        #expect(explicit.missing(in:"已处理") == ["@lee:b"])
        #expect(String(explicit.render(AttributedString("@lee:b.")).characters) == "@Lee.")
    }

    private var room: ChatRoom {
        var room = ChatRoom(id:"!r:s")
        room.members = ["@me:s":"Me","@lee:a":"Lee","@lee:b":"Lee","@bot:s":"Agent","broken":"Not a user"]
        room.ingest([MatrixEvent(event_id:"$q",sender:"@bot:s",type:"m.room.message",origin_server_ts:1,
                                 state_key:nil,redacts:nil,content:["body":.string("请确认")])])
        return room
    }

    @Test func onlyJoinedMembersCanBePickedAndSameNamesRemainDistinct() throws {
        var chat = room
        let members = chat.mentionCandidates(excluding:"@me:s",query:"lee")
        #expect(members.map(\.id) == ["@lee:a","@lee:b"])
        #expect(members.map(\.token) == ["@lee:a","@lee:b"])
        #expect(chat.mentionCandidates(excluding:"@me:s",query:"").count == 3)
        #expect(chat.mentionCandidates(excluding:"@me:s",query:"age").first?.id == "@bot:s")
        chat.members["@lee:b"] = nil
        #expect(chat.mentionCandidates(excluding:"@me:s",query:"lee:b").isEmpty)
    }

    @Test func typingSelectingAndDeletingMentionPreservesOtherText() throws {
        let candidates = room.mentionCandidates(excluding:"@me:s",query:"Lee")
        var draft = Draft(text:"user@lee")
        #expect(draft.mentionQuery() == nil)
        draft.text = "hi\n@le"
        #expect(draft.mentionQuery() == "le")
        draft.insertMention(try #require(candidates.last))
        #expect(draft.text == "hi\n@lee:b ")
        draft.insertMention(try #require(candidates.first))
        #expect(draft.text == "hi\n@lee:b @lee:a ")
        #expect(draft.targets == ["@lee:b","@lee:a"])
        draft.text = "@lee:bad @lee:a，收到"
        #expect(draft.targets == ["@lee:a"])
        draft.text = ""
        draft.text = "@lee:a pasted"
        #expect(draft.targets.isEmpty)
    }

    @Test func insertingAtCursorPreservesUnicodeAndFollowingWords() throws {
        let member = try #require(room.mentionCandidates(excluding:"@me:s",query:"bot").first)
        var draft = Draft(text:"你好👋🏽 @bo结尾")
        #expect(draft.mentionQuery(at:7) == "bo")
        let next = draft.insertMention(member,at:7)
        #expect(draft.text == "你好👋🏽 @bot 结尾")
        #expect(next == 9)
        #expect(draft.targets == ["@bot:s"])
        draft.insertMention(member,at:0)
        #expect(draft.text == "@bot 你好👋🏽 @bot 结尾")
        #expect(draft.targets == ["@bot:s"])
    }

    @Test func groupQuoteDoesNotImplicitlyMentionWorker() {
        var draft = Draft(text:"请继续跟进",reply:"$q")
        let plain = draft.addressed(draft.text,in:room,user:"@me:s",leader:nil,agents:["@bot:s"])
        #expect(plain.ids.isEmpty && plain.text == draft.text)
        draft.mention = "@bot:s"
        #expect(draft.addressed(draft.text,in:room,user:"@me:s",leader:nil,agents:["@bot:s"]).ids == ["@bot:s"])
    }

    @Test func replyIncludesAuthorAndExplicitAccountsWithoutRetargetingLeader() throws {
        var draft = Draft(text:"@le",reply:"$q")
        draft.insertMention(try #require(room.mentionCandidates(excluding:"@me:s",query:"lee").first))
        draft.text += "收到"
        let out = draft.addressed(draft.text,in:room,user:"@me:s",leader:"@leader:s")
        #expect(out.text == "@bot @lee:a 收到")
        #expect(out.ids == ["@lee:a","@bot:s"])
        #expect(draft.addressed(draft.text,in:room,user:"@bot:s",leader:nil).ids == ["@lee:a"])
        draft.mention = "@bot:s"
        #expect(draft.addressed(draft.text,in:room,user:"@me:s",leader:nil).ids == out.ids)
        var removed = room
        removed.ingest([MatrixEvent(event_id:"$r",sender:"@bot:s",type:"m.room.redaction",origin_server_ts:2,
                                    state_key:nil,redacts:"$q",content:[:])])
        draft.mention = nil
        #expect(draft.addressed(draft.text,in:removed,user:"@me:s",leader:"@leader:s").ids == ["@lee:a"])
        #expect(removed.quote("$q") == "原消息已撤回")
        #expect(removed.quote("$not-loaded") == "原消息尚未加载")
    }

    @Test func quoteOmitsOnlyVerifiedTeamReferenceInstructions() throws {
        let team = try JSONDecoder().decode(Team.self,from:Data(#"{"name":"dev"}"#.utf8))
        let file = TeamFile(team:"dev",root:"teams/dev/shared/",components:["report.txt"],directory:false,size:nil)
        let text = TeamFile.body("请阅读",references:[file])
        var chat = room
        for (id,body) in [("$a",text),("$b",TeamFile.body("",references:[file])),("$c",text + "!")] {
            chat.ingest([MatrixEvent(event_id:id,sender:"@bot:s",type:"m.room.message",origin_server_ts:2,
                                     state_key:nil,redacts:nil,content:["body":.string(body)])])
        }
        #expect(chat.quote("$a",teams:[team]) == "请阅读")
        #expect(chat.quote("$b",teams:[team]) == "report.txt")
        #expect(chat.quote("$c",teams:[team]) == text + "!")
        #expect(chat.quote("$a",teams:[]) == text)
    }

    @Test func cancellingAnEditRestoresTheUnsentReplyAndExactMention() throws {
        var draft = Draft(text:"草稿 ",mention:"@bot:s",reply:"$q")
        let member = try #require(room.mentionCandidates(excluding:"@me:s",query:"lee").last)
        draft.insertMention(member)
        let original = draft.text
        let message = ChatMessage(id:"$edit",sender:"@me:s",timestamp:1,body:"旧消息",content:[:])
        draft.beginEditing(message,in:room,user:"@me:s")
        #expect(draft.edit == "$edit" && draft.reply == nil && draft.mention == nil)
        draft.text = "修改中"
        draft.beginEditing(message,in:room,user:"@me:s")
        #expect(draft.text == "修改中")
        let restored = try #require(draft.restoredDraft)
        #expect(restored.edit == nil && restored.reply == "$q" && restored.text == original)
        #expect(restored.inlineMentions == [member] && restored.mention == "@bot:s")
        #expect(restored.restoredDraft == nil)
        var empty = Draft()
        empty.beginEditing(message,in:room,user:"@me:s")
        #expect(empty.restoredDraft == nil)
    }

    @Test func editingCannotReplaceAnUploadOrFailedSend() {
        let file = Attachment(name:"test.txt",mime:"text/plain",data:Data("test".utf8))
        let message = ChatMessage(id:"$edit",sender:"@me:s",timestamp:1,body:"旧消息",content:[:])
        for var draft in [Draft(attachment:file,text:"配文"),Draft(text:"重试",failed:true),Draft(reading:UUID())] {
            let transaction = draft.transaction
            draft.beginEditing(message,in:room,user:"@me:s")
            #expect(draft.edit == nil && draft.transaction == transaction)
            #expect(draft.text != "旧消息")
        }
    }

    @Test func editsKeepCurrentMentionsAndNotifyOnlyAddedAccounts() throws {
        var chat = room
        let original: [String:JSONValue] = ["body":.string("@bot hi"),"m.mentions":.object(["user_ids":.array([.string("@bot:s")])])]
        chat.ingest([MatrixEvent(event_id:"$edit",sender:"@me:s",type:"m.room.message",origin_server_ts:3,
                                 state_key:nil,redacts:nil,content:original)])
        var draft = Draft(mention:"@old:s")
        draft.beginEditing(try #require(chat.messages.last),in:chat,user:"@me:s")
        draft.insertMention(try #require(chat.mentionCandidates(excluding:"@me:s",query:"lee").last))
        var body = draft.text
        var extra = [String:JSONValue]()
        draft.address(&body,extra:&extra,room:chat,user:"@me:s",leader:"@bot:s")
        #expect(extra["m.new_content"]?.object?["m.mentions"]?.object?["user_ids"]?.strings == ["@bot:s","@lee:b"])
        #expect(extra["m.mentions"]?.object?["user_ids"]?.strings == ["@lee:b"])
        #expect(extra["m.relates_to"]?.object?["event_id"] == .string("$edit"))
        draft.text = "替换"
        body = draft.text
        draft.address(&body,extra:&extra,room:chat,user:"@me:s",leader:"@bot:s")
        #expect(extra["m.new_content"]?.object?["m.mentions"]?.object?["user_ids"]?.strings == [])
        #expect(body == "* 替换")
    }

    @Test func recipientsWithoutVisibleTokensRemainVisibleAndEditable() throws {
        var chat = room
        let content: [String:JSONValue] = ["body":.string("@bot hi"),
            "m.mentions":.object(["user_ids":.array([.string("@bot:s"),.string("@lee:b"),.string("@lee:b")])])]
        chat.ingest([MatrixEvent(event_id:"$hidden",sender:"@me:s",type:"m.room.message",origin_server_ts:5,
                                 state_key:nil,redacts:nil,content:content)])
        let message = try #require(chat.messages.last)
        #expect(message.missingMentions(in:chat) == ["@lee:b"])
        var draft = Draft()
        draft.beginEditing(message,in:chat,user:"@me:s")
        #expect(draft.text == "@lee:b @bot hi")
        #expect(Set(draft.targets) == ["@lee:b","@bot:s"])
    }
}

@Test(.enabled(if:ProcessInfo.processInfo.environment["AT_IOS_MENTIONS"] == "1"))
func localMentionDirectory() async throws {
    let env = ProcessInfo.processInfo.environment
    let address = try ServerAddress("http://127.0.0.1:18080")
    let api = APIClient()
    let s = try await api.login(matrix:address,controller:address,username:#require(env["AT_IOS_USER"]),
                                password:#require(env["AT_IOS_PASSWORD"]))
    do {
        let snapshot = try await api.sync(s,since:nil)
        var rooms = 0, choices = 0, structured = 0, missing = 0
        for (id,joined) in snapshot.rooms?.join ?? [:] {
            var chat = ChatRoom(id:id)
            chat.ingest(joined.timeline?.events ?? [])
            chat.ingest(try await api.roomState(s,room:id))
            guard !chat.encrypted else { continue }
            rooms += 1
            let members = chat.mentionCandidates(excluding:s.userID,query:"")
            try #require(Set(members.map(\.id)) == Set(chat.members.keys).subtracting([s.userID]))
            for member in members {
                var draft = Draft(text:"@")
                draft.insertMention(member)
                var body = draft.text, extra = [String:JSONValue]()
                draft.address(&body,extra:&extra,room:chat,user:s.userID,leader:nil)
                try #require(extra["m.mentions"]?.object?["user_ids"]?.strings == [member.id])
                choices += 1
            }
            for message in chat.messages where !message.mentionedUsers.isEmpty {
                structured += 1
                if !message.missingMentions(in:chat).isEmpty { missing += 1 }
            }
        }
        print("Mention checks: \(rooms) rooms, \(choices) candidates, \(structured) structured messages, \(missing) without all tokens")
        try #require(choices > 0)
    } catch {
        try? await api.logout(s)
        throw error
    }
    try await api.logout(s)
}
