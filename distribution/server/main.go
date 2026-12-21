package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"mime/multipart"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode/utf8"
)

type service struct {
	appID, secret, key, stateDir string
	client                       *http.Client
	baseURL                      string
	mu                           sync.Mutex
}

type draftInput struct {
	Images             [][]byte `json:"images_base64,omitempty"`
	AppID              string   `json:"app_id"`
	Title              string   `json:"title"`
	Digest             string   `json:"digest"`
	Author             string   `json:"author"`
	Content            string   `json:"content"`
	Cover              []byte   `json:"cover_base64"`
	NeedOpenComment    int      `json:"need_open_comment"`
	OnlyFansCanComment int      `json:"only_fans_can_comment"`
}

type receipt struct {
	ImageURLs []string `json:"image_urls,omitempty"`
	Thumb     string   `json:"thumb_media_id,omitempty"`
	Hash      string   `json:"request_hash"`
	Status    string   `json:"status"`
	MediaID   string   `json:"media_id,omitempty"`
}

var keyPattern = regexp.MustCompile(`^[a-f0-9]{64}$`)

func respond(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(value); err != nil {
		log.Print("response write failed")
	}
}

func (s *service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == "GET" && r.URL.Path == "/healthz" {
		respond(w, 200, map[string]any{"status": "ok", "credentials_ready": s.appID != "" && s.secret != ""})
		return
	}
	expected, supplied := sha256.Sum256([]byte("Bearer "+s.key)), sha256.Sum256([]byte(r.Header.Get("Authorization")))
	if len(s.key) < 32 || subtle.ConstantTimeCompare(expected[:], supplied[:]) != 1 {
		respond(w, 401, map[string]string{"error": "unauthorized"})
		return
	}
	if r.Method == "GET" && r.URL.Path == "/v1/account" {
		respond(w, 200, map[string]any{"body_images": true, "app_id": s.appID, "credentials_ready": s.appID != "" && s.secret != ""})
		return
	}
	if s.appID == "" || s.secret == "" {
		respond(w, 503, map[string]string{"error": "wechat_credentials_missing"})
		return
	}
	if strings.HasPrefix(r.URL.Path, "/v1/operations/") && r.Method == "GET" {
		key := strings.TrimPrefix(r.URL.Path, "/v1/operations/")
		if !keyPattern.MatchString(key) {
			respond(w, 400, map[string]string{"error": "invalid_key"})
			return
		}
		s.mu.Lock()
		defer s.mu.Unlock()
		data, err := os.ReadFile(filepath.Join(s.stateDir, key+".json"))
		if err != nil {
			respond(w, 404, map[string]string{"error": "operation_not_found"})
			return
		}
		var saved receipt
		if json.Unmarshal(data, &saved) != nil {
			respond(w, 500, map[string]string{"error": "receipt_invalid"})
			return
		}
		respond(w, 200, saved)
		return
	}
	if r.Method == "POST" && r.URL.Path == "/v1/drafts" {
		decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 15<<20))
		decoder.DisallowUnknownFields()
		var input draftInput
		if decoder.Decode(&input) != nil {
			respond(w, 400, map[string]string{"error": "invalid_json"})
			return
		}
		var extra any
		if decoder.Decode(&extra) != io.EOF {
			respond(w, 400, map[string]string{"error": "trailing_json"})
			return
		}
		key := r.Header.Get("Idempotency-Key")
		if !keyPattern.MatchString(key) || input.AppID != s.appID || input.Title == "" || input.Content == "" || utf8.RuneCountInString(input.Title) > 32 || utf8.RuneCountInString(input.Author) > 16 || utf8.RuneCountInString(input.Digest) > 120 || utf8.RuneCountInString(input.Content) >= 20000 || len(input.Content) >= 1<<20 || len(input.Cover) == 0 || len(input.Cover) > 10<<20 || input.NeedOpenComment < 0 || input.NeedOpenComment > 1 || input.OnlyFansCanComment < 0 || input.OnlyFansCanComment > 1 {
			respond(w, 400, map[string]string{"error": "invalid_draft_or_account"})
			return
		}
		kind := http.DetectContentType(input.Cover)
		if kind != "image/png" && kind != "image/jpeg" {
			respond(w, 400, map[string]string{"error": "cover_must_be_png_or_jpeg"})
			return
		}
		lower := strings.ToLower(input.Content)
		if strings.Contains(lower, "<script") || strings.Contains(lower, "<iframe") || strings.Contains(lower, "<img") || !validImages(input) {
			respond(w, 400, map[string]string{"error": "invalid_markup_or_images"})
			return
		}
		// ponytail: one account, serialize creates; split locks by account if multi-account support is required.
		s.mu.Lock()
		defer s.mu.Unlock()
		result, err := s.create(r.Context(), key, input)
		if err != nil {
			respond(w, 502, map[string]string{"error": err.Error()})
			return
		}
		respond(w, 200, result)
		return
	}
	if r.Method == "GET" && (r.URL.Path == "/v1/drafts" || strings.HasPrefix(r.URL.Path, "/v1/drafts/")) {
		token, err := s.token(r.Context())
		if err != nil {
			respond(w, 502, map[string]string{"error": err.Error()})
			return
		}
		endpoint := "draft/get"
		payload := map[string]any{"media_id": strings.TrimPrefix(r.URL.Path, "/v1/drafts/")}
		if r.URL.Path == "/v1/drafts" {
			endpoint = "draft/batchget"
			offset := 0
			if raw := r.URL.Query().Get("offset"); raw != "" {
				if _, err = fmt.Sscanf(raw, "%d", &offset); err != nil || offset < 0 {
					respond(w, 400, map[string]string{"error": "invalid_offset"})
					return
				}
			}
			payload = map[string]any{"offset": offset, "count": 20, "no_content": 1}
		}
		result, err := s.call(r.Context(), endpoint, payload, token)
		if err != nil {
			respond(w, 502, map[string]string{"error": err.Error()})
			return
		}
		respond(w, 200, result)
		return
	}
	respond(w, 404, map[string]string{"error": "not_found"})
}

func (s *service) request(ctx context.Context, endpoint, contentType string, body io.Reader, token string) (map[string]any, error) {
	target := s.baseURL + endpoint
	if token != "" {
		separator := "?"
		if strings.Contains(target, "?") {
			separator = "&"
		}
		target += separator + "access_token=" + url.QueryEscape(token)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, target, body)
	if err != nil {
		return nil, errors.New("wechat_request_invalid")
	}
	req.Header.Set("Content-Type", contentType)
	res, err := s.client.Do(req)
	if err != nil {
		return nil, errors.New("wechat_network_error")
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("wechat_http_%d", res.StatusCode)
	}
	var data map[string]any
	if json.NewDecoder(io.LimitReader(res.Body, 4<<20)).Decode(&data) != nil {
		return nil, errors.New("wechat_response_invalid")
	}
	if code, ok := data["errcode"].(float64); ok && code != 0 {
		return nil, fmt.Errorf("wechat_error_%.0f", code)
	}
	if endpoint == "draft/get" {
		if items, ok := data["news_item"].([]any); ok {
			for _, item := range items {
				if article, ok := item.(map[string]any); ok {
					delete(article, "url")
				}
			}
		}
	}
	return data, nil
}

func (s *service) call(ctx context.Context, endpoint string, payload any, token string) (map[string]any, error) {
	data, err := json.Marshal(payload)
	if err != nil {
		return nil, errors.New("payload_invalid")
	}
	return s.request(ctx, endpoint, "application/json", bytes.NewReader(data), token)
}

func (s *service) token(ctx context.Context) (string, error) {
	data, err := s.call(ctx, "stable_token", map[string]any{"grant_type": "client_credential", "appid": s.appID, "secret": s.secret, "force_refresh": false}, "")
	if err != nil {
		return "", err
	}
	token, _ := data["access_token"].(string)
	if token == "" {
		return "", errors.New("wechat_token_missing")
	}
	return token, nil
}

func (s *service) writeReceipt(file string, saved receipt) error {
	data, err := json.Marshal(saved)
	if err != nil {
		return errors.New("receipt_encode_failed")
	}
	f, err := os.CreateTemp(s.stateDir, "receipt-")
	if err != nil {
		return errors.New("receipt_write_failed")
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err != nil {
		f.Close()
		return errors.New("receipt_write_failed")
	}
	if err = f.Sync(); err != nil {
		f.Close()
		return errors.New("receipt_sync_failed")
	}
	if err = f.Close(); err != nil {
		return errors.New("receipt_close_failed")
	}
	if err = os.Rename(f.Name(), file); err != nil {
		return errors.New("receipt_commit_failed")
	}
	return nil
}

func (s *service) create(ctx context.Context, key string, input draftInput) (map[string]any, error) {
	canonical, err := json.Marshal(input)
	if err != nil {
		return nil, errors.New("payload_invalid")
	}
	sum := sha256.Sum256(canonical)
	digest := hex.EncodeToString(sum[:])
	file := filepath.Join(s.stateDir, key+".json")
	var saved receipt
	previous, err := os.ReadFile(file)
	if err == nil {
		if json.Unmarshal(previous, &saved) != nil || saved.Hash != digest {
			return nil, errors.New("idempotency_conflict")
		}
		if saved.MediaID == "" {
			return nil, errors.New("previous_outcome_unknown_inspect_drafts")
		}
	} else if !os.IsNotExist(err) {
		return nil, errors.New("receipt_read_failed")
	}
	token, err := s.token(ctx)
	if err != nil {
		return nil, err
	}
	if saved.MediaID == "" {
		for offset := 0; ; offset += 20 {
			data, listErr := s.call(ctx, "draft/batchget", map[string]any{"offset": offset, "count": 20, "no_content": 1}, token)
			if listErr != nil {
				return nil, listErr
			}
			total, ok := data["total_count"].(float64)
			items, itemsOK := data["item"].([]any)
			if !ok || !itemsOK {
				return nil, errors.New("draft_list_invalid")
			}
			for _, item := range items {
				raw, _ := json.Marshal(item)
				var entry struct {
					Content struct {
						News []struct {
							Title string `json:"title"`
						} `json:"news_item"`
					} `json:"content"`
				}
				if json.Unmarshal(raw, &entry) != nil {
					return nil, errors.New("draft_list_invalid")
				}
				for _, article := range entry.Content.News {
					if article.Title == input.Title {
						return nil, errors.New("same_title_draft_exists")
					}
				}
			}
			if offset+len(items) >= int(total) {
				break
			}
			if len(items) == 0 {
				return nil, errors.New("draft_list_incomplete")
			}
		}
		for _, image := range input.Images {
			uploaded, e := s.uploadImage(ctx, token, "media/uploadimg", image)
			if e != nil {
				return nil, e
			}
			link, _ := uploaded["url"].(string)
			if !cdnImage(link) {
				return nil, errors.New("invalid_image_url")
			}
			saved.ImageURLs = append(saved.ImageURLs, link)
		}
		input.Content = embedImages(input.Content, saved.ImageURLs)
		if utf8.RuneCountInString(input.Content) >= 20000 || len(input.Content) >= 1<<20 {
			return nil, errors.New("rendered_content_too_large")
		}
		material, err := s.uploadImage(ctx, token, "material/add_material?type=image", input.Cover)
		if err != nil {
			return nil, err
		}
		thumb, _ := material["media_id"].(string)
		if thumb == "" {
			return nil, errors.New("cover_id_missing")
		}
		saved.Hash, saved.Status, saved.Thumb = digest, "unknown", thumb
		if err = s.writeReceipt(file, saved); err != nil {
			return nil, err
		}
		result, err := s.call(ctx, "draft/add", map[string]any{"articles": []any{map[string]any{"article_type": "news", "title": input.Title, "digest": input.Digest, "author": input.Author, "content": input.Content, "thumb_media_id": thumb, "need_open_comment": input.NeedOpenComment, "only_fans_can_comment": input.OnlyFansCanComment}}}, token)
		if err != nil {
			return nil, err
		}
		saved.MediaID, _ = result["media_id"].(string)
		if saved.MediaID == "" {
			return nil, errors.New("draft_outcome_unknown")
		}
		saved.Status = "draft_saved"
		if err = s.writeReceipt(file, saved); err != nil {
			return nil, err
		}
	}
	result, err := s.call(ctx, "draft/get", map[string]string{"media_id": saved.MediaID}, token)
	if err != nil {
		return nil, err
	}
	return map[string]any{"status": "draft_saved", "media_id": saved.MediaID, "news_item": result["news_item"]}, nil
}

func (s *service) uploadImage(ctx context.Context, token, endpoint string, data []byte) (map[string]any, error) {
	var upload bytes.Buffer
	writer := multipart.NewWriter(&upload)
	name := "cover.png"
	if http.DetectContentType(data) == "image/jpeg" {
		name = "cover.jpg"
	}
	part, partErr := writer.CreateFormFile("media", name)
	if partErr != nil {
		return nil, errors.New("cover_encode_failed")
	}
	if _, err := part.Write(data); err != nil {
		return nil, errors.New("cover_encode_failed")
	}
	if err := writer.Close(); err != nil {
		return nil, errors.New("cover_encode_failed")
	}
	return s.request(ctx, endpoint, writer.FormDataContentType(), &upload, token)
}

func main() {
	state := os.Getenv("WECHAT_STATE_DIR")
	if state == "" {
		state = "/var/lib/wechat-drafts"
	}
	key := os.Getenv("WECHAT_SERVICE_KEY")
	if len(key) < 32 {
		log.Fatal("WECHAT_SERVICE_KEY must contain at least 32 characters")
	}
	if err := os.MkdirAll(state, 0700); err != nil {
		log.Fatal("state directory unavailable")
	}
	s := &service{appID: os.Getenv("WECHAT_APP_ID"), secret: os.Getenv("WECHAT_APP_SECRET"), key: key, stateDir: state, baseURL: "https://api.weixin.qq.com/cgi-bin/", client: &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}}
	server := &http.Server{Addr: "127.0.0.1:8873", Handler: s, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 180 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 16 << 10}
	log.Print("wechat-drafts listening on loopback port 8873")
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	done := make(chan error, 1)
	go func() { done <- server.ListenAndServe() }()
	select {
	case err := <-done:
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatal("HTTP server stopped")
		}
	case <-ctx.Done():
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		if err := server.Shutdown(shutdownCtx); err != nil {
			if closeErr := server.Close(); closeErr != nil {
				log.Print("HTTP shutdown incomplete")
			}
		}
		<-done
	}
}
