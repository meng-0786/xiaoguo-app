package core

import (
	"context"
	"net/http"
	"strings"
	"testing"
)

func withStrictSecurityForTest(t *testing.T, enabled bool) {
	t.Helper()
	previous := strictSecurityEnabled()
	setStrictSecurityMode(enabled)
	t.Cleanup(func() { setStrictSecurityMode(previous) })
}

func TestStrictSecurityCheckURL(t *testing.T) {
	withStrictSecurityForTest(t, true)
	for _, raw := range []string{
		"http://user:pass@example.com/a",
		"https://localhost/",
		"https://printer.local/",
		"https://nas.internal/",
		"https://router.home.arpa/",
		"ftp://example.com/file",
	} {
		if err := strictSecurityCheckURL(raw); err == nil {
			t.Fatalf("strict mode accepted %q", raw)
		}
	}
	for _, raw := range []string{
		"https://example.com/live/index.m3u8",
		"http://example.com/api",
	} {
		if err := strictSecurityCheckURL(raw); err != nil {
			t.Fatalf("strict mode rejected %q: %v", raw, err)
		}
	}
	setStrictSecurityMode(false)
	if err := strictSecurityCheckURL("https://localhost/"); err != nil {
		t.Fatalf("relaxed mode should accept localhost URL: %v", err)
	}
}

func TestStrictSecurityContextAddsPublicNetworkGuard(t *testing.T) {
	withStrictSecurityForTest(t, true)
	if !requiresPublicNetworkOnly(strictSecurityContext(context.Background())) {
		t.Fatal("strict mode should enable public-network guard")
	}
	if !requiresPublicNetworkOnly(withProxySource(context.Background(), "demo")) {
		t.Fatal("strict mode should guard source requests")
	}
	setStrictSecurityMode(false)
	if requiresPublicNetworkOnly(strictSecurityContext(context.Background())) {
		t.Fatal("relaxed mode should not add public-network guard")
	}
}

func TestStrictRedirectRejectsHTTPSDowngrade(t *testing.T) {
	withStrictSecurityForTest(t, true)
	previous, _ := http.NewRequest(http.MethodGet, "https://example.com/a", nil)
	next, _ := http.NewRequest(http.MethodGet, "http://example.com/b", nil)
	if err := strictRedirectCheck(next, []*http.Request{previous}); err == nil ||
		!strings.Contains(err.Error(), "HTTPS") {
		t.Fatalf("downgrade error = %v", err)
	}
	// 同级 HTTP 跳转是允许的（严格模式只禁止 HTTPS 降级和危险目标）。
	previousHTTP, _ := http.NewRequest(http.MethodGet, "http://example.com/a", nil)
	if err := strictRedirectCheck(next, []*http.Request{previousHTTP}); err != nil {
		t.Fatalf("plain http redirect rejected: %v", err)
	}
	local, _ := http.NewRequest(http.MethodGet, "http://localhost/b", nil)
	if err := strictRedirectCheck(local, []*http.Request{previousHTTP}); err == nil {
		t.Fatal("redirect to localhost should be rejected in strict mode")
	}
}
