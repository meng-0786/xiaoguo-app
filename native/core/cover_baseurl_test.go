package core

import "testing"

func TestNativeNormalizeRelativeCoverFallsBackToModuleHost(t *testing.T) {
	const sourceID = "cover_host_fallback"
	manifest := `{"id":"` + sourceID + `","name":"Cover Host Fallback","version":"1.0.0","runtime":"js","api":1,"adult":false,"hosts":["img.example.com"]}`
	code := `module.exports = {
		categories() { return []; },
		catalogPage() { return { items: [], hasMore: false }; },
		detail() { return { drama: {}, chapters: [] }; },
		resolveMedia() { return { url: "" }; }
	};`
	module, err := parseModule([]byte(manifest), []byte(code))
	if err != nil {
		t.Fatal(err)
	}
	Register(module.descriptor(), module.provider)
	t.Cleanup(func() { Unregister(sourceID) })

	got := NativeNormalize(Drama{
		ID:    sourceID + ":1",
		Title: "相对封面测试",
		Cover: "/upload/poster.jpg",
	})
	if got.Cover != "https://img.example.com/upload/poster.jpg" {
		t.Fatalf("relative cover = %q", got.Cover)
	}
	if base := (&Downloader{}).providerBaseURL(sourceID); base != "https://img.example.com" {
		t.Fatalf("cover referer base = %q", base)
	}
}
