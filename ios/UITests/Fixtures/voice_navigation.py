# Local fixture for the iOS voice navigation UI test. Run with Python 3.9+.
import json
from pathlib import Path
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

USER = '@qa:test.local'
ASSISTANT = '@end-team:test.local'
ROOM = '!end-team:test.local'
PLATFORM_USER = '@manager:test.local'
PLATFORM_ROOM = '!agentteams:test.local'
TEAM_ROOM = '!end-team-group:test.local'
TASK = {'task_id': 'release', 'title': 'Release Task', 'status': 'completed', 'team_id': 'end-team'}
FILES = [
    {'name': 'release-notes.md', 'artifactId': 'release-notes', 'size': 2580},
    {'name': 'verification-report.pdf', 'artifactId': 'verification-report', 'size': 128400},
]
def room_state(name, assistant):
    return [
        {'type': 'm.room.name', 'state_key': '', 'content': {'name': name}},
        *[{'type': 'm.room.member', 'state_key': user, 'sender': user, 'content': {'membership': 'join'}}
          for user in [USER, assistant]],
    ]


STATE = room_state('End Team助手', ASSISTANT)
PLATFORM_STATE = room_state('Teami', PLATFORM_USER)
TEAM_STATE = room_state('End Team', ASSISTANT)
WELCOME = {
    'type': 'm.room.message', 'event_id': '$qa-welcome', 'sender': ASSISTANT,
    'origin_server_ts': int(time.time() * 1000),
    'content': {'msgtype': 'm.text', 'body': 'Voice navigation test room',
                'org.agentteams.assistant_reminder': {'recipient': USER, 'title': '发布提醒'}},
}
PLATFORM_WELCOME = WELCOME | {
    'event_id': '$qa-platform-welcome', 'sender': PLATFORM_USER,
    'content': {'msgtype': 'm.text', 'body': '你好，我是 Teami。'},
}
PLATFORM_FILE = PLATFORM_WELCOME | {
    'event_id': '$qa-platform-file',
    'content': {'msgtype': 'm.file', 'body': 'proof.md', 'url': 'mxc://local/proof'},
}
TEAM_MESSAGE = WELCOME | {
    'event_id': '$qa-team-message',
    'content': {'msgtype': 'm.text', 'body': '本周同步纪要'},
}


def history_line(i):
    return WELCOME | {'event_id':'$short-' + str(i), 'origin_server_ts':WELCOME['origin_server_ts'] + i,
                      'content':{'msgtype':'m.text','body':'Short message ' + str(i)}}


def tail_events(phase):
    now = int(time.time() * 1000)
    def event(key, content, delta=0):
        return WELCOME | {'event_id': '$' + key, 'origin_server_ts': now + delta,
                                   'content': content}
    if phase == 11:
        return [event('reading-' + str(i), {'msgtype':'m.text', 'body':'Reading position ' + str(i)}, i-62)
                for i in range(61)] + tail_events(1)[-2:]
    if phase == 13:
        content = tail_events(1)[-1]['content']
        content['org.agentteams.run']['blocks'].append({
            'type':'tool_call', 'tool_name':'read_file', 'tool_call_id':'latest', 'status':'running'})
        return [event('working-edit', {'msgtype':'m.notice','body':'Working',
            'm.relates_to':{'rel_type':'m.replace','event_id':'$working'}, 'm.new_content':content})]
    if phase == 12:
        return [event('incoming-' + str(i), {'msgtype':'m.text', 'body':'Incoming reply ' + str(i)}, i-30)
                for i in range(28)]
    if phase == 4:
        text = '本次任务分为正反两方，双方依次发言并进行交叉质询。' * 8
        return [event('speech', {'msgtype': 'm.text', 'body': text,
                   'org.agentteams.progress_only': True,
                   'org.agentteams.run': {'version': '1', 'run_id': 'debate',
                       'blocks': [{'type': 'text', 'text': text}]}}),
                ]
    if phase == 3:
        return [event('followup', {'msgtype': 'm.text', 'body': '补充消息'})]
    if phase == 1:
        history = [event('old-' + str(i), {'msgtype': 'm.text', 'body': 'Earlier message ' + str(i)},
                         i - 30) for i in range(24)]
        steps = [{'type': 'tool_call', 'tool_name': 'bash', 'tool_call_id': str(i),
                  'status': 'failed' if i == 3 else 'succeeded'} for i in range(19)]
        start = event('run', {'msgtype': 'm.notice', 'body': 'Running',
            'com.agentteams.execution': {'run_id': 'tail', 'message_run_id': 'tail',
                'controllers': [USER], 'status': 'running', 'capabilities': ['stop']}}, -1)
        return history + [start, event('working', {'msgtype': 'm.notice', 'body': 'Working',
            'org.agentteams.run_id': 'tail', 'org.agentteams.progress_only': True,
            'org.agentteams.run': {'version': '1', 'run_id': 'tail', 'blocks': steps}})]
    text = '检查完成\n\n|项目|检查结果|\n|---|---|\n' + ''.join(
        f'|项目 {i}|检查结果已核对|\n' for i in range(26)) + '\n回复已完整显示'
    return [event('final', {'msgtype': 'm.text', 'org.agentteams.run_id': 'tail', 'body': text}),
            event('done', {'msgtype': 'm.notice', 'body': 'Completed', 'com.agentteams.execution':
                  {'run_id': 'tail', 'message_run_id': 'tail', 'controllers': [USER],
                   'status': 'completed'}}, 1)]


class Fixture(BaseHTTPRequestHandler):
    avatar = 'open-peeps-1'
    topics = {}
    tail_phase = 0
    sparse = False
    page_requests = 0
    large_graph = False


    def unified_auth(self):
        return self.headers.get('Authorization') == 'Bearer qa-fixture' and not self.headers.get('Cookie')

    def do_PUT(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if '/send/m.room.message/' in self.path and '!topic-' in unquote(self.path):
            return self.reply({'event_id':'$first'})
        unified = self.path == '/api/v1/avatars/human/qa' and self.unified_auth()
        if unified and json.loads(body) == {'preset': 'local-example'}:
            Fixture.avatar = 'open-peeps-2'
            self.send_response(204)
            self.end_headers()
            return
        self.reply({}, 400)

    def reply(self, body, status=200):
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == '/api/v1/collaboration-files':
            if not self.unified_auth():
                return self.reply({}, 401)
            if parse_qs(url.query).get('team') != ['end-team']:
                return self.reply({'error': 'unexpected team'}, 400)
            return self.reply({'root': 'teams/End Team/shared/', 'objects': [
                {'key': 'team-checklist.md', 'size': 128, 'isPrefix': False},
            ]})
        if url.path.startswith('/api/v1/avatars/') and not self.unified_auth():
            return self.reply({}, 401)
        if url.path == '/api/v1/avatars/presets':
            if url.query != 'kind=human':
                return self.reply({}, 401)
            return self.reply({'series': [{'id': 'local', 'label': '测试系列'}],
                               'presets': [{'series': 'local', 'id': 'local-example', 'label': '示例头像'}]})
        if url.path in (
                        '/api/v1/avatars/presets/local-example.png', '/api/v1/avatars/human/qa'):
            name = 'open-peeps-2' if url.path.endswith('.png') else Fixture.avatar
            data = (Path(__file__).resolve().parents[2] / 'Sources/ATUI/Avatars' / (name + '.png')).read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'image/png')
            self.end_headers()
            return self.wfile.write(data)
        if url.path.startswith('/api/v1/secure-inputs/'):
            return self.reply({}, 410)
        if url.path == '/api/v1/assistant/conversations':
            main = ROOM if 'team=' in url.query else PLATFORM_ROOM
            return self.reply({'mainRoomId':main,'topics':list(Fixture.topics.get(main,{}).values())})
        if url.path == '/fixture/archivedActive':
            Fixture.active_archived = True
            return self.reply({})
        if url.path == '/_matrix/client/v3/joined_rooms':
            return self.reply({'joined_rooms': [ROOM, PLATFORM_ROOM, TEAM_ROOM]})
        if url.path == '/fixture/largeGraph':
            Fixture.large_graph = True
            return self.reply({})
        if url.path == '/fixture/sparse':
            Fixture.sparse = True
            Fixture.page_requests = 0
            return self.reply({})
        if url.path == '/fixture/pages':
            return self.reply({'requests': Fixture.page_requests})
        if url.path == '/fixture/reset':
            Fixture.sparse = False
            Fixture.large_graph = False
            Fixture.active_archived = False
        if url.path.endswith('/archive') and '/task-rooms/' in url.path:
            return self.reply({'is_task_room': True, 'archived': getattr(Fixture, 'active_archived', False), 'can_archive': True, 'can_delete': True})
        phases = {'/fixture/start': 1, '/fixture/finish': 2, '/fixture/followup': 3, '/fixture/group': 4, '/fixture/longMain': 9, '/fixture/live': 6, '/fixture/tool': 7, '/fixture/finishTopic': 8, '/fixture/topic': 5, '/fixture/reset': 0}
        phases['/fixture/workingAssistant'] = 10
        phases['/fixture/reading'] = 11
        phases['/fixture/incoming'] = 12
        phases['/fixture/growing'] = 13
        if url.path in phases:
            Fixture.tail_phase = phases[url.path]
            return self.reply({})
        if url.path.endswith('/sync'):
            if 'since=' in url.query:
                time.sleep(1)
                phase = Fixture.tail_phase
                if phase == 10:
                    working = PLATFORM_WELCOME | {
                        'event_id': '$working-assistant', 'origin_server_ts': int(time.time() * 1000),
                        'content': {'msgtype': 'm.notice', 'body': 'Running',
                                    'com.agentteams.execution': {'run_id': 'portrait', 'message_run_id': 'portrait',
                                        'controllers': [USER], 'status': 'running', 'capabilities': ['steer', 'stop']}}}
                    return self.reply({'next_batch': 'portrait', 'rooms': {'join': {PLATFORM_ROOM: {
                        'timeline': {'events': [] if 'since=portrait' in url.query else [working]}}}}})
                if phase == 9:
                    now = int(time.time()*1000)
                    events = [PLATFORM_WELCOME | {'event_id':'$main'+str(i), 'origin_server_ts':now+i,
                              'content':{'msgtype':'m.text','body':('历史回复 ' + str(i) + '。')*(i%15+1)}} for i in range(80)]
                    events.append(PLATFORM_WELCOME | {'event_id':'$mainEnd','origin_server_ts':now+80,
                                  'content':{'msgtype':'m.text','body':'主会话最后一条回复'}})
                    return self.reply({'next_batch':'main', 'rooms':{'join':{PLATFORM_ROOM:{
                        'timeline':{'events':[] if 'since=main' in url.query else events}}}}})
                if phase in (6,7,8):
                    item = next(iter(Fixture.topics[PLATFORM_ROOM].values()))
                    cursor = 'live-' + str(phase)
                    since = parse_qs(url.query)['since'][0]
                    if phase == 6:
                        events = [PLATFORM_WELCOME | {'event_id':'$first','sender':USER,'origin_server_ts':int(time.time()*1000)-10,
                                  'content':{'msgtype':'m.text','body':'check'}}] + tail_events(1)[-2:]
                        events[-1]['content']['org.agentteams.run']['blocks'] = [{'type':'thinking','content':'检查配置'}]
                    elif phase == 7:
                        tool = tail_events(1)[-1]
                        tool['event_id'] = '$tool'
                        tool['content'] = {'msgtype':'m.notice','body':'* Updated',
                            'm.new_content':tool['content'],
                            'm.relates_to':{'rel_type':'m.replace','event_id':'$working'}}
                        events = [tool]
                    else:
                        events = tail_events(2)
                        events[0]["content"]["org.agentteams.progress_only"] = True
                    for event in events[1 if phase == 6 else 0:]:
                        event['sender'] = PLATFORM_USER
                    return self.reply({'next_batch':cursor, 'rooms':{'join':{item['roomId']:{
                        'timeline':{'events':[] if since == cursor else events}}}}})
                if phase and phase != 5:
                    since = parse_qs(url.query)['since'][0]
                    cursor = 'tail-' + str(phase)
                    events = [] if since == cursor else tail_events(phase)
                    return self.reply({'next_batch': cursor, 'rooms': {'join': {
                        (TEAM_ROOM if phase == 4 else ROOM): {'timeline': {'events': events}}}}})
                return self.reply({'next_batch': 'sync'})
            timeline = {'events': [WELCOME]}
            if Fixture.sparse:
                timeline = {'events': [history_line(100)], 'prev_batch':'receipts', 'limited':True}
            return self.reply({'next_batch': 'sync', 'rooms': {'join': {
                ROOM: {'state': {'events': STATE}, 'timeline': timeline,
                       'unread_notifications': {'notification_count': 0 if Fixture.sparse else 1}},
                PLATFORM_ROOM: {'state': {'events': PLATFORM_STATE}, 'timeline': {'events': [PLATFORM_WELCOME, PLATFORM_FILE]}},
                TEAM_ROOM: {'state': {'events': TEAM_STATE}, 'timeline': {'events': [TEAM_MESSAGE]}},
            }}})
        responses = {
            '/api/v1/me': {'name': 'qa', 'permissionLevel': 1, 'accessibleTeams': ['end-team']},
            '/api/v1/teams': {'teams': [{'name': 'end-team', 'teamName': 'End Team', 'admin': {'name': 'qa', 'matrixUserId': USER},
                                        'leaderName': 'end-team-leader', 'leaderDMRoomID': ROOM, 'teamRoomID': TEAM_ROOM}]},
            '/api/v1/managers': {'managers': [
                {'name': 'default', 'phase': 'Running', 'agentStatus': 'running', 'matrixUserID': PLATFORM_USER, 'roomID': PLATFORM_ROOM},
                {'name': 'end-team-leader', 'phase': 'Running', 'state': 'Sleeping', 'matrixUserID': ASSISTANT, 'leaderDMRoomID': ROOM},
            ]},
            '/api/v1/workers': {'workers': []},
            '/api/v1/tasks': {'tasks': [
                TASK | {'main_task_id': 'release', 'source_room_id': PLATFORM_ROOM},
                {'task_id': 'proof', 'main_task_id': 'proof', 'task_kind': 'main', 'title': 'Proof', 'status': 'running', 'room_id': TEAM_ROOM, 'source_room_id': PLATFORM_ROOM},
                {'task_id': 'sample', 'main_task_id': 'proof', 'task_kind': 'execution', 'parent_task_id': 'proof', 'title': 'Sample', 'status': 'completed'},
                {'task_id': 'audit', 'main_task_id': 'audit', 'title': 'Audit', 'status': 'blocked', 'room_id': TEAM_ROOM, 'source_room_id': PLATFORM_ROOM, 'assigned_to': 'Alice'}], 'complete': True},
            '/api/v1/projects': {'projects': []},
            '/api/v1/task-rooms/archived': {'rooms': []},
            '/api/v1/humans/qa/files/release-notes.md': {'message': 'Voice preview fixture'},
            '/api/v1/humans/qa/files': {'entries': [{'name': 'release-notes.md', 'path': 'files/release-notes.md', 'type': 'file'}]},
            '/api/v1/tasks/audit': {'task': {
                'id': 'audit', 'title': 'Audit', 'status': 'blocked',
                'nodes': [{'id': 'input', 'taskId': 'input', 'title': '核对输入', 'status': 'blocked'}],
            }},
            '/api/v1/tasks/release': {'task': TASK | {'id': 'release', 'team': 'end-team', 'nodes': [{'id': 'check', 'taskId': 'check', 'title': '回归测试'}], 'artifacts': FILES}},
            '/api/v1/tasks/release/files': {'files': FILES},
        }
        if os.getenv('AT_IOS_TASK_LOADING_TEST') == '1':
            if url.path == '/api/v1/tasks/audit/meta':
                return self.reply({'task_kind': 'main', 'status': 'blocked'})
            if url.path == '/api/v1/tasks/audit/files':
                time.sleep(4)
                return self.reply({'files': []})
        if Fixture.large_graph and url.path == '/api/v1/tasks/release':
            # Overflow both axes even at the minimum zoom so the drag tests actual scrolling.
            nodes = responses[url.path]['task']['nodes']
            for i in range(7):
                nodes.append({'id': f'step-{i}', 'taskId': f'step-{i}', 'title': f'阶段 {i}',
                              'dependsOn': [nodes[-1]['taskId']]})
            nodes.extend({'id': f'check-{i}', 'taskId': f'check-{i}', 'title': f'检查 {i}',
                          'dependsOn': ['step-6']} for i in range(8))
        if os.getenv('AT_IOS_PREPARING_TASK') == '1':
            responses['/api/v1/tasks']['tasks'][0]['status'] = 'planned'
            if url.path == '/api/v1/tasks/release':
                detail = responses[url.path]['task']
                detail['status'] = 'planned'
                if getattr(Fixture, 'opened_release', False):
                    detail['roomId'] = TEAM_ROOM
                Fixture.opened_release = True
        if os.getenv('AT_IOS_BOARD_ROWS') == '1' and url.path == '/api/v1/tasks':
            responses[url.path]['tasks'].extend(
                TASK | {'task_id': f'clip-{i}', 'main_task_id': f'clip-{i}', 'title': f'视频片段 {i:02d}',
                        'created_at': f'2026-12-20T10:{i:02d}:00Z', 'completed_at': f'2026-12-20T10:{i:02d}:42Z'}
                for i in range(1, 19))
        state = PLATFORM_STATE if '!topic-' in unquote(url.path) else STATE
        for room_id, room_events in [(PLATFORM_ROOM, PLATFORM_STATE), (TEAM_ROOM, TEAM_STATE)]:
            if '/rooms/' + room_id + '/' in unquote(url.path):
                state = room_events
                break
        if url.path.endswith('/members'):
            return self.reply({'chunk': state[1:]})
        if url.path.endswith('/state'):
            return self.reply(state)
        if url.path.endswith('/messages') and '!topic-' in unquote(url.path) and Fixture.tail_phase == 5:
            now = int(time.time() * 1000)
            messages = [PLATFORM_WELCOME | {'event_id': '$topic-' + str(i), 'origin_server_ts': now + i,
                'sender': USER if i % 2 == 0 else PLATFORM_USER,
                'content': {'msgtype':'m.text','body':'讨论记录 ' + str(i) + ('这是一条历史消息。' * (1 if i % 2 == 0 else 17))}} for i in range(33)]
            messages.append(PLATFORM_WELCOME | {'event_id':'$card','origin_server_ts':now+33,
                'content':{'msgtype':'m.text','body':'[secure_input:' + 'a' * 32 + ']'}})
            messages.append(messages[-1] | {'event_id':'$repeat-card','origin_server_ts':now+34})
            return self.reply({'chunk':messages[::-1]})
        if url.path.endswith('/messages'):
            if Fixture.sparse and '/rooms/' + ROOM + '/' in unquote(url.path):
                Fixture.page_requests += 1
                cursor = parse_qs(url.query)['from'][0]
                if cursor == 'receipts':
                    return self.reply({'chunk':[{'type':'com.agentteams.session_receipt',
                        'event_id':'$receipt-' + str(i), 'content':{}} for i in range(50)], 'end':'99'})
                start = int(cursor)
                end = max(0,start - 3)
                return self.reply({'chunk':[history_line(i) for i in range(start,end,-1)],
                                   'end':str(end) if end else None})
            return self.reply({'chunk': []})
        return self.reply(responses.get(url.path, {}))

    def do_DELETE(self):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        main = ROOM if 'team' in query else PLATFORM_ROOM
        key = query['id'][0]
        if query['mainRoomId'][0] != main or not Fixture.topics[main][key].get('archivedAt'):
            return self.reply({},409)
        del Fixture.topics[main][key]
        return self.reply({'id':key,'deleted':True})

    def do_PATCH(self):
        url = urlsplit(self.path)
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        main = ROOM if 'team=' in url.query else PLATFORM_ROOM
        if url.path != '/api/v1/assistant/conversations' or data.get('mainRoomId') != main:
            return self.reply({},403)
        item = Fixture.topics[main][data['id']]
        if 'title' in data:
            item['title'] = data['title']
            return self.reply(item)
        item['archivedAt'] = time.time()*1000 if data['archived'] else 0
        return self.reply(item)

    def do_POST(self):
        content = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        url = urlsplit(self.path)
        if url.path == '/api/v1/assistant/conversations':
            value = json.loads(content)
            main = ROOM if 'team=' in url.query else PLATFORM_ROOM
            if value['mainRoomId'] != main:
                return self.reply({},403)
            key = value['id']
            item = Fixture.topics.setdefault(main,{}).setdefault(key,{'id':key,'roomId':'!topic-'+key+':test.local',
                'title':value['message'][:18],'createdAt':time.time()*1000})
            return self.reply(item)
        if url.path.endswith('/login'):
            return self.reply({'access_token': 'qa-fixture', 'user_id': USER})
        if "/join/" in url.path:
            return self.reply({"room_id":unquote(url.path.split("/join/")[1])})
        if url.path == '/_matrix/client/v3/search':
            return self.reply({'search_categories': {'room_events': {'results': [{'result': TEAM_MESSAGE}]}}})
        if url.path != '/api/v1/navigation/resolve':
            return self.reply({})
        request = json.loads(content)
        print('navigation request', request, flush=True)
        expected = {
            '打开 End Team 文件区': ('assistants', False, {'action': 'open_team_files', 'target': 'End Team'}),
            '打开发布任务下的回归测试': ('workbench', False, {'action': 'open_subtask', 'scope': 'Release Task', 'target': '回归测试'}),
            '预览 release-notes.md': ('assistants', False, {'action': 'preview_file', 'target': 'release-notes.md'}),
            '查看 End Team 的消息已读状态': ('assistants', False, {'action': 'open_room', 'target': 'End Team'}),
            '打开 Audit 任务的来源消息': ('assistants', False, {'action': 'open_task_source', 'target': 'Audit'}),
            '打开 Audit 任务的协作会话': ('workbench', False, {'action': 'open_task_chat', 'target': 'Audit'}),
            '在 End Team 里搜同步': ('workbench', False, {'action': 'search_room', 'scope': 'End Team', 'target': '同步'}),
            '打开发布任务': ('chat', False, {'action': 'open_task', 'target': 'Release Task'}),
            '查看这个任务的产物': ('task', True, {'action': 'open_task_artifacts', 'scope': 'current_task'}),
            '打开 End Team 助手': ('artifacts', True, {'action': 'open_assistant', 'target': 'End Team'}),
            '导航到发布任务': ('workbench', False, {'action': 'open_task', 'target': 'Release Task'}),
            '打开我的收藏': ('chat', False, {'action': 'open_bookmarks'}),
            '打开 End Team 团队': ('teams', False, {'action': 'open_team', 'target': 'End Team'}),
            '打开 End Team 群聊': ('team', False, {'action': 'open_team_chat', 'target': 'End Team'}),
            # Proof and Audit share TEAM_ROOM, so there is no unique current task.
            '搜会话同步': ('chat', False, {'action': 'search', 'scope': 'current_chat', 'target': '同步'}),
            '搜索任务 Release': ('chat', False, {'action': 'search', 'scope': 'tasks', 'target': 'Release'}),
            '看 Release Task 的拓扑': ('workbench', False, {'action': 'open_task_view', 'scope': 'topology', 'target': 'Release Task'}),
            '搜索我的文件 release': ('task', True, {'action': 'search', 'scope': 'files', 'target': 'release'}),
        }
        if request['text'] not in expected:
            return self.reply({'error': 'unexpected navigation request'}, 400)
        page, has_task, response = expected[request['text']]
        if request['page'] != page or request['hasCurrentTask'] != has_task:
            return self.reply({'error': 'incorrect page context'}, 400)
        return self.reply(response)


ThreadingHTTPServer(('127.0.0.1', int(os.getenv('AT_FIXTURE_PORT','19653'))), Fixture).serve_forever()
