package sync

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Session is an authenticated Supabase user session.
type Session struct {
	UserID       string
	Email        string
	AccessToken  string
	RefreshToken string
	ExpiresAt    time.Time
}

// AuthClient signs users in/out and restores sessions.
type AuthClient interface {
	Configured() bool
	Session() *Session
	SignInEmail(ctx context.Context, email, password string) (*Session, error)
	SignUpEmail(ctx context.Context, email, password string) (*Session, error)
	SignOut(ctx context.Context) error
	Restore() (*Session, error)
	// EnsureFresh refreshes the access token when it is near expiry.
	EnsureFresh(ctx context.Context) (*Session, error)
}

// SessionStore persists session tokens securely enough for desktop MVP.
type SessionStore interface {
	Save(session Session) error
	Load() (*Session, error)
	Clear() error
}

// FileSessionStore stores session JSON under DataDir with 0600 permissions.
type FileSessionStore struct {
	Path string
	mu   sync.Mutex
}

func (s *FileSessionStore) Save(session Session) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := os.MkdirAll(filepath.Dir(s.Path), 0o700); err != nil {
		return err
	}
	data, err := json.Marshal(session)
	if err != nil {
		return err
	}
	return os.WriteFile(s.Path, data, 0o600)
}

func (s *FileSessionStore) Load() (*Session, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	data, err := os.ReadFile(s.Path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	var session Session
	if err := json.Unmarshal(data, &session); err != nil {
		return nil, err
	}
	return &session, nil
}

func (s *FileSessionStore) Clear() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	err := os.Remove(s.Path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}

// HTTPAuth talks to Supabase GoTrue over HTTP.
type HTTPAuth struct {
	cfg    Config
	client *http.Client
	store  SessionStore
	mu     sync.Mutex
	sess   *Session
}

// refreshSkew refreshes tokens this early before ExpiresAt.
const refreshSkew = 2 * time.Minute

// NewHTTPAuth builds an auth client. When not configured, methods no-op / skip.
func NewHTTPAuth(cfg Config, store SessionStore) *HTTPAuth {
	return &HTTPAuth{
		cfg:    cfg,
		client: &http.Client{Timeout: 30 * time.Second},
		store:  store,
	}
}

func (a *HTTPAuth) Configured() bool { return a.cfg.IsConfigured() }

func (a *HTTPAuth) Session() *Session {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.sess == nil {
		return nil
	}
	cp := *a.sess
	return &cp
}

func (a *HTTPAuth) Restore() (*Session, error) {
	if a.store == nil {
		return nil, nil
	}
	sess, err := a.store.Load()
	if err != nil || sess == nil {
		return sess, err
	}
	a.mu.Lock()
	a.sess = sess
	a.mu.Unlock()
	return sess, nil
}

func (a *HTTPAuth) SignInEmail(ctx context.Context, email, password string) (*Session, error) {
	return a.passwordGrant(ctx, "/auth/v1/token?grant_type=password", email, password)
}

func (a *HTTPAuth) SignUpEmail(ctx context.Context, email, password string) (*Session, error) {
	return a.passwordGrant(ctx, "/auth/v1/signup", email, password)
}

func (a *HTTPAuth) SignOut(ctx context.Context) error {
	a.mu.Lock()
	sess := a.sess
	a.sess = nil
	a.mu.Unlock()
	if sess != nil && sess.AccessToken != "" && a.Configured() {
		_ = a.revokeRemote(ctx, sess.AccessToken)
	}
	if a.store != nil {
		return a.store.Clear()
	}
	return nil
}

func (a *HTTPAuth) EnsureFresh(ctx context.Context) (*Session, error) {
	a.mu.Lock()
	sess := a.sess
	a.mu.Unlock()
	if sess == nil {
		return nil, nil
	}
	if time.Until(sess.ExpiresAt) > refreshSkew {
		cp := *sess
		return &cp, nil
	}
	if sess.RefreshToken == "" {
		cp := *sess
		return &cp, nil
	}
	return a.refreshGrant(ctx, sess.RefreshToken)
}

func (a *HTTPAuth) revokeRemote(ctx context.Context, accessToken string) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, stringsTrimSlash(a.cfg.URL)+"/auth/v1/logout", nil)
	if err != nil {
		return err
	}
	req.Header.Set("apikey", a.cfg.AnonKey)
	req.Header.Set("Authorization", "Bearer "+accessToken)
	resp, err := a.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<16))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("logout HTTP %d", resp.StatusCode)
	}
	return nil
}

func (a *HTTPAuth) refreshGrant(ctx context.Context, refreshToken string) (*Session, error) {
	if !a.Configured() {
		return nil, fmt.Errorf("supabase not configured")
	}
	body, _ := json.Marshal(map[string]string{"refresh_token": refreshToken})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, stringsTrimSlash(a.cfg.URL)+"/auth/v1/token?grant_type=refresh_token", bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("apikey", a.cfg.AnonKey)
	req.Header.Set("Authorization", "Bearer "+a.cfg.AnonKey)

	resp, err := a.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("refresh HTTP %d: %s", resp.StatusCode, string(data))
	}
	return a.applyTokenResponse(data, "")
}

func (a *HTTPAuth) passwordGrant(ctx context.Context, path, email, password string) (*Session, error) {
	if !a.Configured() {
		return nil, fmt.Errorf("supabase not configured")
	}
	body, _ := json.Marshal(map[string]string{"email": email, "password": password})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, stringsTrimSlash(a.cfg.URL)+path, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("apikey", a.cfg.AnonKey)
	req.Header.Set("Authorization", "Bearer "+a.cfg.AnonKey)

	resp, err := a.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("auth HTTP %d: %s", resp.StatusCode, string(data))
	}
	return a.applyTokenResponse(data, email)
}

func (a *HTTPAuth) applyTokenResponse(data []byte, fallbackEmail string) (*Session, error) {
	var raw struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		ExpiresIn    int    `json:"expires_in"`
		User         struct {
			ID    string `json:"id"`
			Email string `json:"email"`
		} `json:"user"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, err
	}
	expiresIn := raw.ExpiresIn
	if expiresIn <= 0 {
		expiresIn = 3600
	}
	sess := &Session{
		UserID:       raw.User.ID,
		Email:        raw.User.Email,
		AccessToken:  raw.AccessToken,
		RefreshToken: raw.RefreshToken,
		ExpiresAt:    time.Now().UTC().Add(time.Duration(expiresIn) * time.Second),
	}
	if sess.Email == "" {
		sess.Email = fallbackEmail
	}
	a.mu.Lock()
	if sess.UserID == "" && a.sess != nil {
		sess.UserID = a.sess.UserID
	}
	if sess.Email == "" && a.sess != nil {
		sess.Email = a.sess.Email
	}
	if sess.RefreshToken == "" && a.sess != nil {
		sess.RefreshToken = a.sess.RefreshToken
	}
	defer a.mu.Unlock()
	if sess.AccessToken == "" {
		// GoTrue returns a user without a session when email confirmation is required.
		return nil, fmt.Errorf("confirm your email before signing in")
	}
	if a.store != nil {
		if err := a.store.Save(*sess); err != nil {
			return nil, fmt.Errorf("save session: %w", err)
		}
	}
	a.sess = sess
	cp := *sess
	return &cp, nil
}

func stringsTrimSlash(s string) string {
	for len(s) > 0 && s[len(s)-1] == '/' {
		s = s[:len(s)-1]
	}
	return s
}

// FakeAuth is an in-memory auth client for tests.
type FakeAuth struct {
	mu     sync.Mutex
	sess   *Session
	UserID string // optional override for account-switch tests
}

func (f *FakeAuth) Configured() bool { return true }

func (f *FakeAuth) Session() *Session {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.sess == nil {
		return nil
	}
	cp := *f.sess
	return &cp
}

func (f *FakeAuth) SignInEmail(_ context.Context, email, _ string) (*Session, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	uid := f.UserID
	if uid == "" {
		uid = "user-1"
	}
	f.sess = &Session{
		UserID:       uid,
		Email:        email,
		AccessToken:  "tok",
		RefreshToken: "ref",
		ExpiresAt:    time.Now().UTC().Add(time.Hour),
	}
	cp := *f.sess
	return &cp, nil
}

func (f *FakeAuth) SignUpEmail(ctx context.Context, email, password string) (*Session, error) {
	return f.SignInEmail(ctx, email, password)
}

func (f *FakeAuth) SignOut(context.Context) error {
	f.mu.Lock()
	f.sess = nil
	f.mu.Unlock()
	return nil
}

func (f *FakeAuth) Restore() (*Session, error) { return f.Session(), nil }

func (f *FakeAuth) EnsureFresh(context.Context) (*Session, error) { return f.Session(), nil }

var _ AuthClient = (*HTTPAuth)(nil)
var _ AuthClient = (*FakeAuth)(nil)
