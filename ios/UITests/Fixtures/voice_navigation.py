# Local fixture for the iOS voice navigation UI test. Run with Python 3.9+.
import json
from pathlib import Path
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit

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
PLATFORM_STATE = room_state('AgentTeams 助手', PLATFORM_USER)
TEAM_STATE = room_state('End Team', ASSISTANT)
WELCOME = {
    'type': 'm.room.message', 'event_id': '$qa-welcome', 'sender': ASSISTANT,
    'origin_server_ts': int(time.time() * 1000),
    'content': {'msgtype': 'm.text', 'body': 'Voice navigation test room',
                'org.agentteams.assistant_reminder': {'recipient': USER, 'title': '发布提醒'}},
}
PLATFORM_WELCOME = WELCOME | {
    'event_id': '$qa-platform-welcome', 'sender': PLATFORM_USER,
    'content': {'msgtype': 'm.text', 'body': '你好，我是 AgentTeams 助手。'},
}
PLATFORM_FILE = PLATFORM_WELCOME | {
    'event_id': '$qa-platform-file',
    'content': {'msgtype': 'm.file', 'body': 'proof.md', 'url': 'mxc://local/proof'},
}
TEAM_MESSAGE = WELCOME | {
    'event_id': '$qa-team-message',
    'content': {'msgtype': 'm.text', 'body': '本周同步纪要'},
}


class Fixture(BaseHTTPRequestHandler):
    avatar = 'open-peeps-1'
    topics = {}


    def do_PUT(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if '/send/m.room.message/' in self.path and '!topic-' in unquote(self.path):
            return self.reply({'event_id':'$first'})
        if (self.path == '/dashboard/api/agentteams/avatars/human/qa/' and
                self.headers.get('Cookie') == 'at_dash_sess=qa' and
                self.headers.get('Authorization') == 'Bearer qa-fixture' and
                json.loads(body) == {'preset': 'local-example'}):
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
        if url.path == '/dashboard/api/agentteams/avatars/presets/':
            if self.headers.get('Cookie') != 'at_dash_sess=qa' or url.query != 'kind=human':
                return self.reply({}, 401)
            return self.reply({'series': [{'id': 'local', 'label': '测试系列'}],
                               'presets': [{'series': 'local', 'id': 'local-example', 'label': '示例头像'}]})
        if url.path in ('/dashboard/avatars/local/local-example.png', '/dashboard/api/agentteams/avatars/human/qa/'):
            name = Fixture.avatar if url.path.endswith('/') else 'open-peeps-2'
            data = (Path(__file__).resolve().parents[2] / 'Sources/ATUI/Avatars' / (name + '.png')).read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'image/png')
            self.end_headers()
            return self.wfile.write(data)
        if url.path == '/api/v1/assistant/conversations':
            main = ROOM if 'team=' in url.query else PLATFORM_ROOM
            return self.reply({'mainRoomId':main,'topics':list(Fixture.topics.get(main,{}).values())})
        if url.path.endswith('/archive') and '/task-rooms/' in url.path:
            return self.reply({'is_task_room': True, 'archived': False, 'can_archive': True, 'can_delete': True})
        if url.path.endswith('/sync'):
            if 'since=' in url.query:
                time.sleep(1)
                return self.reply({'next_batch': 'sync'})
            return self.reply({'next_batch': 'sync', 'rooms': {'join': {
                ROOM: {'state': {'events': STATE}, 'timeline': {'events': [WELCOME]},
                       'unread_notifications': {'notification_count': 1}},
                PLATFORM_ROOM: {'state': {'events': PLATFORM_STATE}, 'timeline': {'events': [PLATFORM_WELCOME, PLATFORM_FILE]}},
                TEAM_ROOM: {'state': {'events': TEAM_STATE}, 'timeline': {'events': [TEAM_MESSAGE]}},
            }}})
        responses = {
            '/api/v1/me': {'name': 'qa', 'permissionLevel': 1, 'accessibleTeams': ['end-team']},
            '/api/v1/teams': {'teams': [{'name': 'end-team', 'teamName': 'End Team', 'admin': {'name': 'qa', 'matrixUserId': USER},
                                        'leaderName': 'end-team-leader', 'leaderDMRoomID': ROOM, 'teamRoomID': TEAM_ROOM}]},
            '/api/v1/managers': {'managers': [
                {'name': 'default', 'phase': 'Running', 'matrixUserID': PLATFORM_USER, 'roomID': PLATFORM_ROOM},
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
        if os.getenv('AT_IOS_BOARD_ROWS') == '1' and url.path == '/api/v1/tasks':
            responses[url.path]['tasks'].extend(
                TASK | {'task_id': f'clip-{i}', 'main_task_id': f'clip-{i}', 'title': f'视频片段 {i:02d}',
                        'created_at': f'2026-12-20T10:{i:02d}:00Z', 'completed_at': f'2026-12-20T10:{i:02d}:42Z'}
                for i in range(1, 19))
        state = STATE
        for room_id, room_events in [(PLATFORM_ROOM, PLATFORM_STATE), (TEAM_ROOM, TEAM_STATE)]:
            if '/rooms/' + room_id + '/' in unquote(url.path):
                state = room_events
                break
        if url.path.endswith('/members'):
            return self.reply({'chunk': state[1:]})
        if url.path.endswith('/state'):
            return self.reply(state)
        if url.path.endswith('/messages'):
            return self.reply({'chunk': []})
        return self.reply(responses.get(url.path, {}))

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
        if url.path == '/dashboard/api/auth/login/':
            self.send_response(200)
            self.send_header('Set-Cookie', 'at_dash_sess=qa; Path=/')
            self.end_headers()
            return self.wfile.write(json.dumps({'success': True, 'mode': 'matrix', 'user': {'username':'qa'},
                'matrix': {'userId': USER, 'accessToken': 'dashboard-fixture'}}).encode())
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
            '搜会话同步': ('chat', True, {'action': 'search', 'scope': 'current_chat', 'target': '同步'}),
            '搜索任务 Release': ('chat', True, {'action': 'search', 'scope': 'tasks', 'target': 'Release'}),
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
