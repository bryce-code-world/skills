package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
)

func TestDraftServiceAuthAndPendingCredentials(t *testing.T) {
	s := &service{key: strings.Repeat("k", 32), appID: "account"}
	for _, tt := range []struct {
		path, auth string
		status     int
	}{
		{"/healthz", "", 200}, {"/v1/account", "", 401}, {"/v1/account", "Bearer " + s.key, 200}, {"/v1/drafts", "Bearer " + s.key, 503},
	} {
		r := httptest.NewRequest("GET", tt.path, nil)
		r.Header.Set("Authorization", tt.auth)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != tt.status {
			t.Fatalf("%s got %d want %d", tt.path, w.Code, tt.status)
		}
	}
}

func TestDraftServiceConcurrencyPersistenceAndFailure(t *testing.T) {
	var adds, uploads, bodies atomic.Int32
	var fail atomic.Bool
	cover, _ := base64.StdEncoding.DecodeString("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==")
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/stable_token" && r.URL.Query().Get("access_token") != "private-token" {
			t.Error("token query missing")
		}
		var data any
		switch r.URL.Path {
		case "/stable_token":
			data = map[string]any{"access_token": "private-token"}
		case "/draft/batchget":
			data = map[string]any{"total_count": 0, "item": []any{}}
		case "/media/uploadimg":
			bodies.Add(1)
			file, _, e := r.FormFile("media")
			if e != nil {
				t.Error(e)
			} else {
				file.Close()
			}
			data = map[string]any{"url": "https://mmbiz.qpic.cn/test/a?x=1&y=2"}
		case "/material/add_material":
			uploads.Add(1)
			if r.URL.Query().Get("type") != "image" {
				t.Error("material type missing")
			}
			if err := r.ParseMultipartForm(1 << 20); err != nil {
				t.Error(err)
			}
			if r.MultipartForm != nil {
				defer r.MultipartForm.RemoveAll()
			}
			data = map[string]any{"media_id": "cover"}
		case "/draft/add":
			adds.Add(1)
			raw, _ := io.ReadAll(r.Body)
			if !bytes.Contains(raw, []byte(`"article_type":"news"`)) || !bytes.Contains(raw, []byte(`"thumb_media_id":"cover"`)) {
				t.Error("draft payload mismatch")
			}
			if bytes.Contains(raw, []byte("WECHATIMGPH_")) || !bytes.Contains(raw, []byte("mmbiz.qpic.cn/test/a")) {
				t.Error("image slot not replaced")
			}
			if fail.Load() {
				data = map[string]any{"errcode": 48001, "errmsg": "do-not-expose-private-token"}
			} else {
				data = map[string]any{"media_id": "draft"}
			}
		case "/draft/get":
			data = map[string]any{"news_item": []any{map[string]any{"title": "Title", "content": "<p>Body</p>", "thumb_media_id": "cover", "url": "private-preview"}}}
		default:
			t.Error("unexpected endpoint: " + r.URL.Path)
			w.WriteHeader(500)
			return
		}
		if err := json.NewEncoder(w).Encode(data); err != nil {
			t.Error(err)
		}
	}))
	t.Cleanup(upstream.Close)
	state := t.TempDir()
	s := &service{key: strings.Repeat("k", 32), appID: "account", secret: "secret", stateDir: state, baseURL: upstream.URL + "/", client: upstream.Client()}
	input := draftInput{AppID: "account", Title: "Title", Content: "<p>Body</p><p>WECHATIMGPH_1</p>", Images: [][]byte{cover}, Cover: cover}
	raw, err := json.Marshal(input)
	if err != nil {
		t.Fatal(err)
	}
	request := func(key string, body []byte) *httptest.ResponseRecorder {
		r := httptest.NewRequest("POST", "/v1/drafts", bytes.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+s.key)
		r.Header.Set("Idempotency-Key", key)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		return w
	}
	var wg sync.WaitGroup
	for range 3 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			w := request(strings.Repeat("a", 64), raw)
			if w.Code != 200 || !strings.Contains(w.Body.String(), `"media_id":"draft"`) {
				t.Errorf("unexpected draft response %d %s", w.Code, w.Body.String())
			}
			if strings.Contains(w.Body.String(), "private-") {
				t.Error("sensitive output")
			}
		}()
	}
	wg.Wait()
	if adds.Load() != 1 || uploads.Load() != 1 || bodies.Load() != 1 {
		t.Fatalf("duplicate upstream mutations: adds=%d uploads=%d", adds.Load(), uploads.Load())
	}
	changed := input
	changed.Title = "Changed"
	other, _ := json.Marshal(changed)
	if w := request(strings.Repeat("a", 64), other); w.Code != 502 {
		t.Fatal("conflicting key accepted")
	}
	fail.Store(true)
	w := request(strings.Repeat("b", 64), raw)
	if w.Code != 502 || strings.Contains(w.Body.String(), "private-token") {
		t.Fatal("unsafe error", w.Body.String())
	}
	fail.Store(false)
	// Restarted service retains unknown state and cannot submit the same operation again.
	s = &service{key: s.key, appID: s.appID, secret: s.secret, stateDir: state, baseURL: upstream.URL + "/", client: upstream.Client()}
	w = request(strings.Repeat("b", 64), raw)
	if w.Code != 502 || !strings.Contains(w.Body.String(), "previous_outcome_unknown") {
		t.Fatal("unknown outcome retried", w.Body.String())
	}
	if adds.Load() != 2 {
		t.Fatal("unexpected retry")
	}
	for _, tt := range []struct {
		field string
		value any
	}{{"app_id", "wrong"}, {"content", "<script>x</script>"}, {"cover_base64", "bad"}} {
		var invalid map[string]any
		if err := json.Unmarshal(raw, &invalid); err != nil {
			t.Fatal(err)
		}
		invalid[tt.field] = tt.value
		body, _ := json.Marshal(invalid)
		if w := request(strings.Repeat("c", 64), body); w.Code != 400 {
			t.Fatalf("invalid %s accepted", tt.field)
		}
	}
	r := httptest.NewRequest("POST", "/v1/publish", nil)
	r.Header.Set("Authorization", "Bearer "+s.key)
	out := httptest.NewRecorder()
	s.ServeHTTP(out, r)
	if out.Code != 404 {
		t.Fatal("unexpected publishing route")
	}
	entries, err := os.ReadDir(state)
	if err != nil || len(entries) != 2 {
		t.Fatalf("receipt count %d, error %v", len(entries), err)
	}
}

func TestSlots(t *testing.T) {
	if !validImages(draftInput{Content: "text"}) || validImages(draftInput{Content: "WECHATIMGPH_1"}) || validImages(draftInput{Content: "WECHATIMGPH_1", Images: [][]byte{[]byte("bad")}}) {
		t.Fatal("invalid image validation")
	}
	if cdnImage("https://mmbiz.qpic.cn.example.org/a") || cdnImage("javascript:bad") {
		t.Fatal("invalid CDN accepted")
	}
	if got := embedImages("WECHATIMGPH_1 WECHATIMGPH_10", []string{"a", "b"}); !strings.Contains(got, `src="b"`) || strings.Contains(got, "/>0") {
		t.Fatal(got)
	}
}
