package core

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type moduleAuthRoundTrip func(*http.Request) (*http.Response, error)

func (fn moduleAuthRoundTrip) RoundTrip(request *http.Request) (*http.Response, error) {
	return fn(request)
}

func moduleAuthResponse(status int, location, body string, request *http.Request) *http.Response {
	header := make(http.Header)
	if location != "" {
		header.Set("Location", location)
	}
	return &http.Response{
		StatusCode: status, Status: http.StatusText(status), Header: header,
		Body: io.NopCloser(strings.NewReader(body)), ContentLength: int64(len(body)), Request: request,
	}
}

func TestGitHubAuthURLOnlyAllowsGitHubDomains(t *testing.T) {
	allowed := []string{
		"https://github.com/acme/mods",
		"https://api.github.com/repos/acme/mods/contents/index.json",
		"https://raw.githubusercontent.com/acme/mods/main/index.json",
		"https://codeload.github.com/acme/mods/zip/main",
		"https://release-assets.githubusercontent.com/signed/blob",
	}
	for _, address := range allowed {
		parsed, _ := http.NewRequest(http.MethodGet, address, nil)
		if !isGitHubAuthURL(parsed.URL) {
			t.Fatalf("expected allowed: %s", address)
		}
	}
	for _, address := range []string{
		"https://gh-proxy.org/https://github.com/acme/mods",
		"https://cdn.jsdelivr.net/gh/acme/mods@main/index.json",
		"https://fastly.jsdelivr.net/gh/acme/mods@main/index.json",
		"https://evil-github.com/acme/mods",
		"https://github.com.evil.example/acme/mods",
	} {
		parsed, _ := http.NewRequest(http.MethodGet, address, nil)
		if isGitHubAuthURL(parsed.URL) {
			t.Fatalf("must not send token to: %s", address)
		}
	}
}

func TestGitHubModuleDownloadSendsTokenAndStripsOnRedirect(t *testing.T) {
	var requests []*http.Request
	transport := moduleAuthRoundTrip(func(request *http.Request) (*http.Response, error) {
		requests = append(requests, request)
		if len(requests) == 1 {
			return moduleAuthResponse(http.StatusFound, "https://cdn.example.com/signed.zip", "", request), nil
		}
		return moduleAuthResponse(http.StatusOK, "", "PK-ZIP-DATA", request), nil
	})
	engine := &nativeEngine{downloader: &Downloader{client: &http.Client{Transport: transport}}}
	got, err := engine.fetchLimitedGitHub(
		context.Background(),
		"https://api.github.com/repos/acme/mods/contents/private.zip?ref=main",
		"fine_grained_secret",
		"application/vnd.github.raw",
		1024,
	)
	if err != nil || string(got) != "PK-ZIP-DATA" {
		t.Fatalf("download = %q, %v", got, err)
	}
	if len(requests) != 2 {
		t.Fatalf("requests = %d", len(requests))
	}
	if requests[0].Header.Get("Authorization") != "Bearer fine_grained_secret" {
		t.Fatal("initial GitHub request missing bearer token")
	}
	if requests[0].Header.Get("Accept") != "application/vnd.github.raw" {
		t.Fatalf("accept = %q", requests[0].Header.Get("Accept"))
	}
	if requests[1].Header.Get("Authorization") != "" {
		t.Fatal("redirect to non-GitHub host leaked Authorization")
	}
}

func TestModuleDownloadIgnoresTokenOnNonGitHubURL(t *testing.T) {
	var authorization string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		authorization = r.Header.Get("Authorization")
		_, _ = w.Write([]byte("public-zip"))
	}))
	defer server.Close()
	engine := &nativeEngine{downloader: &Downloader{client: server.Client()}}
	got, err := engine.downloadModulePackage(context.Background(), server.URL+"/module.zip", "must_not_leak")
	if err != nil || string(got) != "public-zip" {
		t.Fatalf("download = %q, %v", got, err)
	}
	if authorization != "" {
		t.Fatal("non-GitHub module URL received Authorization")
	}
}

func TestGitHubModuleDownloadReportsInvalidToken(t *testing.T) {
	transport := moduleAuthRoundTrip(func(request *http.Request) (*http.Response, error) {
		return moduleAuthResponse(http.StatusUnauthorized, "", `{"message":"Bad credentials"}`, request), nil
	})
	engine := &nativeEngine{downloader: &Downloader{client: &http.Client{Transport: transport}}}
	_, err := engine.fetchLimitedGitHub(
		context.Background(),
		"https://api.github.com/repos/acme/mods/contents/index.json",
		"expired", "application/vnd.github.raw", 1024,
	)
	if err == nil || !strings.Contains(err.Error(), "token 无效或已过期") || errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("err = %v", err)
	}
}
