# Local fixture for the iOS voice navigation UI test. Run with Python 3.9+.
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit

USER = '@qa:test.local'
ASSISTANT = '@end-team:test.local'
ROOM = '!end-team:test.local'
PLATFORM_USER = '@manager:test.local'
PLATFORM_ROOM = '!agentteams:test.local'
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
WELCOME = {
    'type': 'm.room.message', 'event_id': '$qa-welcome', 'sender': ASSISTANT,
    'origin_server_ts': int(time.time() * 1000),
    'content': {'msgtype': 'm.text', 'body': 'Voice navigation test room'},
}
PLATFORM_WELCOME = WELCOME | {
    'event_id': '$qa-platform-welcome', 'sender': PLATFORM_USER,
    'content': {'msgtype': 'm.text', 'body': '你好，我是 AgentTeams 助手。'},
}


class Fixture(BaseHTTPRequestHandler):
    def reply(self, body, status=200):
        data = json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path.endswith('/sync'):
            if 'since=' in url.query:
                time.sleep(1)
                return self.reply({'next_batch': 'sync'})
            return self.reply({'next_batch': 'sync', 'rooms': {'join': {
                ROOM: {'state': {'events': STATE}, 'timeline': {'events': [WELCOME]}},
                PLATFORM_ROOM: {'state': {'events': PLATFORM_STATE}, 'timeline': {'events': [PLATFORM_WELCOME]}},
            }}})
        responses = {
            '/api/v1/me': {'name': 'qa', 'permissionLevel': 1, 'accessibleTeams': ['end-team']},
            '/api/v1/teams': {'teams': [{'name': 'end-team', 'teamName': 'End Team', 'admin': {'name': 'qa', 'matrixUserId': USER},
                                        'leaderName': 'end-team-leader', 'leaderDMRoomID': ROOM}]},
            '/api/v1/managers': {'managers': [
                {'name': 'default', 'matrixUserID': PLATFORM_USER, 'roomID': PLATFORM_ROOM},
                {'name': 'end-team-leader', 'matrixUserID': ASSISTANT, 'leaderDMRoomID': ROOM},
            ]},
            '/api/v1/workers': {'workers': []},
            '/api/v1/tasks': {'tasks': [TASK], 'complete': True},
            '/api/v1/projects': {'projects': []},
            '/api/v1/task-rooms/archived': {'rooms': []},
            '/api/v1/tasks/release': {'task': TASK | {'id': 'release', 'team': 'end-team', 'nodes': [], 'artifacts': FILES}},
            '/api/v1/tasks/release/files': {'files': FILES},
        }
        state = PLATFORM_STATE if '/rooms/' + PLATFORM_ROOM + '/' in unquote(url.path) else STATE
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
        if url.path.endswith('/login'):
            return self.reply({'access_token': 'qa-fixture', 'user_id': USER})
        if url.path != '/api/v1/navigation/resolve':
            return self.reply({})
        request = json.loads(content)
        print('navigation request', request, flush=True)
        expected = {
            '打开发布任务': ('chat', False, {'action': 'open_task', 'target': 'Release Task'}),
            '查看这个任务的产物': ('task', True, {'action': 'open_task_artifacts', 'scope': 'current_task'}),
            '打开 End Team 助手': ('artifacts', True, {'action': 'open_assistant', 'target': 'End Team'}),
            '导航到发布任务': ('workbench', False, {'action': 'open_task', 'target': 'Release Task'}),
            '打开我的待办': ('chat', False, {'action': 'open_inbox', 'target': 'me', 'scope': 'personal'}),
        }
        if request['text'] not in expected:
            return self.reply({'error': 'unexpected navigation request'}, 400)
        page, has_task, response = expected[request['text']]
        if request['page'] != page or request['hasCurrentTask'] != has_task:
            return self.reply({'error': 'incorrect page context'}, 400)
        return self.reply(response)


ThreadingHTTPServer(('127.0.0.1', 19653), Fixture).serve_forever()
