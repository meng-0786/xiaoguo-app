package core

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeSizedCacheFile(t *testing.T, path string, size int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, bytes.Repeat([]byte("x"), size), 0600); err != nil {
		t.Fatal(err)
	}
}

func TestTrimCacheToKeepsTotalWithinLimit(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t, filepath.Join(base, "data"), filepath.Join(base, "cache"), filepath.Join(base, "data", "downloads"))
	old := filepath.Join(engine.cacheDirectory, "old.tmp")
	mid := filepath.Join(engine.cacheDirectory, "mid.tmp")
	fresh := filepath.Join(engine.cacheDirectory, "fresh.tmp")
	writeSizedCacheFile(t, old, 40*1024)
	writeSizedCacheFile(t, mid, 40*1024)
	writeSizedCacheFile(t, fresh, 40*1024)
	now := time.Now()
	_ = os.Chtimes(old, now.Add(-3*time.Hour), now.Add(-3*time.Hour))
	_ = os.Chtimes(mid, now.Add(-2*time.Hour), now.Add(-2*time.Hour))
	_ = os.Chtimes(fresh, now, now)

	limit := int64(80 * 1024)
	engine.trimCacheTo(limit)
	if got := engine.cacheBytes(); got > limit {
		t.Fatalf("cache bytes = %d, want <= %d", got, limit)
	}
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("oldest cache file should be evicted: %v", err)
	}
	if _, err := os.Stat(fresh); err != nil {
		t.Fatalf("newest cache file should stay: %v", err)
	}
}

func TestTrimCacheToUsesCoverLRU(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t, filepath.Join(base, "data"), filepath.Join(base, "cache"), filepath.Join(base, "data", "downloads"))
	key := strings.Repeat("a", 64)
	path := engine.covers.coverPath(key, false)
	writeSizedCacheFile(t, path, 50*1024)
	engine.covers.mu.Lock()
	engine.covers.entries[key] = nativeCoverEntry{size: 50 * 1024, usedAt: time.Now(), updatedAt: time.Now()}
	engine.covers.size = 50 * 1024
	engine.covers.limit = 1 << 30
	engine.covers.mu.Unlock()

	limit := int64(10 * 1024)
	engine.trimCacheTo(limit)
	if got := engine.cacheBytes(); got > limit {
		t.Fatalf("cache bytes = %d, want <= %d", got, limit)
	}
	engine.covers.mu.RLock()
	_, still := engine.covers.entries[key]
	engine.covers.mu.RUnlock()
	if still {
		t.Fatal("evicted cover should be removed from the cache index")
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("evicted cover file should be removed: %v", err)
	}
}

func TestSetStorageLimitsWiresLogLimit(t *testing.T) {
	base := t.TempDir()
	engine := testDataEngine(t, filepath.Join(base, "data"), filepath.Join(base, "cache"), filepath.Join(base, "data", "downloads"))
	diagnostics := newDiagnosticLog(engine.directory)
	engine.downloader = &Downloader{diagnostics: diagnostics}

	engine.setStorageLimits(0, 4)
	diagnostics.mu.Lock()
	got := diagnostics.limit
	diagnostics.mu.Unlock()
	if got != 4*1024*1024 {
		t.Fatalf("diagnostic limit = %d, want 4 MiB", got)
	}

	// 0 = 无上限：不再因大小拒绝/轮转日志。
	engine.setStorageLimits(0, 0)
	diagnostics.mu.Lock()
	got = diagnostics.limit
	diagnostics.mu.Unlock()
	if got != 0 {
		t.Fatalf("unlimited diagnostic limit = %d, want 0", got)
	}
}

func TestDiagnosticLogHonorsSmallLimit(t *testing.T) {
	directory := t.TempDir()
	log := newDiagnosticLog(directory)
	log.setLimitBytes(600)
	for range 30 {
		if err := log.write(diagnosticEvent{Event: "test.event", Message: strings.Repeat("a", 80)}); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{log.path, log.path + ".1"} {
		info, err := os.Stat(name)
		if err != nil {
			continue
		}
		if info.Size() > 600 {
			t.Fatalf("%s size = %d, want <= 600", name, info.Size())
		}
	}
}
