// This file is built only as a Go test overlay of the local Controller.
package server

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	v1beta1 "github.com/agentscope-ai/AgentTeams/agentteams-controller/api/v1beta1"
	"github.com/agentscope-ai/AgentTeams/agentteams-controller/internal/auth"
	"github.com/agentscope-ai/AgentTeams/agentteams-controller/internal/matrix"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"sigs.k8s.io/controller-runtime/pkg/client"
)

func TestMacLifecycle(t *testing.T) {
	ctx := t.Context()
	cfg := matrix.Config{ServerURL: os.Getenv("MAC_TEST_MATRIX"), Domain: "mac-lifecycle.invalid", RegistrationToken: os.Getenv("CONDUWUIT_REGISTRATION_TOKEN")}
	if !strings.HasPrefix(cfg.ServerURL, "http://127.0.0.1:") || cfg.RegistrationToken == "" {
		t.Fatal("disposable server required")
	}
	mx := matrix.NewTuwunelClient(cfg, &http.Client{Timeout: 15 * time.Second})
	password := rand.Text()
	register := func(name string) *matrix.UserCredentials {
		t.Helper()
		u, err := mx.EnsureUser(ctx, matrix.EnsureUserRequest{Username: name, Password: password})
		if err != nil {
			t.Fatal(err)
		}
		if u.UserID != "@"+name+":"+cfg.Domain {
			t.Fatal("unexpected homeserver")
		}
		return u
	}
	service, alice, bob := register("service"), register("alice"), register("bob")
	script, peer := register("fixture"), register("peer")
	cfg.AdminUser, cfg.AdminPassword = service.UserID, service.Password
	mx = matrix.NewTuwunelClient(cfg, &http.Client{Timeout: 15 * time.Second})
	meta := map[string]any{"roomKind": "task_room", "teamName": "alpha", "teamAdmin": map[string]any{"userId": alice.UserID},
		"humanMembers": []any{map[string]any{"userId": bob.UserID}}}
	room, err := mx.CreateRoom(ctx, matrix.CreateRoomRequest{Name: "Mac lifecycle", CreatorToken: alice.AccessToken, Invite: []string{bob.UserID},
		InitialState: []matrix.StateEvent{{Type: "room.meta", Content: meta}}})
	if err != nil {
		t.Fatal(err)
	}
	decline, err := mx.CreateRoom(ctx, matrix.CreateRoomRequest{Name: "Decline invitation", CreatorToken: alice.AccessToken, Invite: []string{bob.UserID}})
	if err != nil {
		t.Fatal(err)
	}

	// Start with a completed execution and an active main task using Controller's own fixtures.
	project, storage, leader, submission := taskReviewFixture(t)
	if w := callTaskReview(project, leader, submission, "Accepted report", true); w.Code != 200 {
		t.Fatal("acceptance fixture failed")
	}
	const key = "teams/alpha/shared/tasks/main/meta.json"
	main, err := project.coordination.read(ctx, key)
	if err != nil {
		t.Fatal(err)
	}
	main["room_id"] = room.RoomID
	blocked := map[string]any{"task_id": "t2", "assigned_to": "worker-cr", "status": "blocked",
		"task_kind": "execution", "main_task_id": "main"}
	main["tasks"] = append(main["tasks"].([]any), blocked)
	putTask(storage, "teams/alpha/shared/tasks/t2/meta.json", blocked)
	putTask(storage, key, main)
	k := project.client
	var team v1beta1.Team
	if err := k.Get(ctx, client.ObjectKey{Namespace: "default", Name: "alpha"}, &team); err != nil {
		t.Fatal(err)
	}
	team.Spec.Admin = &v1beta1.TeamAdminSpec{Name: "alice"}
	if err := k.Update(ctx, &team); err != nil {
		t.Fatal(err)
	}
	for name, u := range map[string]*matrix.UserCredentials{"alice": alice, "bob": bob} {
		person := &v1beta1.Human{ObjectMeta: metav1.ObjectMeta{Namespace: "default", Name: name},
			Spec:   v1beta1.HumanSpec{PermissionLevel: 2, AccessibleTeams: []string{"alpha"}},
			Status: v1beta1.HumanStatus{MatrixUserID: u.UserID}}
		if err := k.Create(ctx, person); err != nil {
			t.Fatal(err)
		}
	}
	mw := auth.NewMiddleware(auth.NewMatrixTokenAuthenticator(k, "default", mx), nil, auth.NewAuthorizer(), k, "default")
	server := NewHTTPServer(":0", ServerDeps{Client: k, APIReader: k, Namespace: "default", MatrixConfig: cfg, MatrixClient: mx, OSS: &mcLikeOSS{Memory: storage}, AuthMw: mw})
	defer server.coordinationCancel()
	httpServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/humans/alice/files/declared.bin", "/api/v1/humans/alice/files/streamed.bin", "/api/v1/humans/alice/files/cancel.bin":
			if strings.HasSuffix(r.URL.Path, "declared.bin") {
				w.Header().Set("Content-Length", "8388608")
			}
			block := make([]byte, 64*1024)
			for i := 0; i < 128; i++ {
				if _, err := w.Write(block); err != nil {
					return
				}
				w.(http.Flusher).Flush()
				time.Sleep(4 * time.Millisecond)
			}
			t.Error("oversize preview read the entire response", r.URL.Path)
		case "/api/v1/humans/alice/files/exact.bin":
			w.Write(make([]byte, 65536))
		case "/api/v1/humans/alice/files/forbidden.bin":
			http.Error(w, "denied", http.StatusForbidden)
		case "/api/v1/humans/alice/files/original.bin":
			w.Write(make([]byte, 8*1024*1024))
		default:
			server.Mux.ServeHTTP(w, r)
		}
	}))
	defer httpServer.Close()
	input, _ := json.Marshal(map[string]string{"matrix": cfg.ServerURL, "controller": httpServer.URL, "room": room.RoomID,
		"decline": decline.RoomID, "password": alice.Password, "fixtureToken": script.AccessToken, "peerToken": peer.AccessToken})
	cmd := exec.CommandContext(ctx, os.Getenv("MAC_TEST_CHECKS"), "--isolated-lifecycle")
	cmd.Stdin = bytes.NewReader(input)
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if err := cmd.Run(); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"main", "t1", "t2"} {
		entries, _, err := storage.ListObjectsRecursive(ctx, "teams/alpha/shared/tasks/"+id+"/", "", 100)
		if err != nil || len(entries) > 0 {
			t.Fatal("task storage still present", id)
		}
	}
}
