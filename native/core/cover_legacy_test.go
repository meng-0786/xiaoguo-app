package core

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestLegacyYeguoAESCBCWithoutManifestCapability(t *testing.T) {
	jpeg := append([]byte{0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 'J', 'F', 'I', 'F'},
		bytes.Repeat([]byte{0x2a, 0x7f, 0x01}, 150)...)
	padded := append([]byte(nil), jpeg...)
	pad := aes.BlockSize - len(padded)%aes.BlockSize
	for range pad {
		padded = append(padded, byte(pad))
	}
	block, err := aes.NewCipher([]byte("f5d965df75336270"))
	if err != nil {
		t.Fatal(err)
	}
	encrypted := make([]byte, len(padded))
	cipher.NewCBCEncrypter(block, []byte("97b60394abc2fbe1")).CryptBlocks(encrypted, padded)

	// 接口 1 的野果 1.0.x 没有 coverDecrypt 能力，带不带 Salted__ 头都要能解。
	for _, body := range [][]byte{encrypted, append([]byte("Salted__12345678"), encrypted...)} {
		if got := nativeDecodeCover(body); !bytes.Equal(got, jpeg) {
			t.Fatalf("legacy AES-CBC cover did not decode: got %d bytes", len(got))
		}
		server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_, _ = w.Write(body)
		}))
		cache := newNativeCoverCache(t.TempDir(), &Downloader{client: server.Client()})
		got, err := cache.loadMemory(context.Background(), LibraryDrama{
			ID: "old_yeguo:1", Source: "old_yeguo", Cover: server.URL + "/poster.jpg",
		}, true)
		server.Close()
		if err != nil || !bytes.Equal(got, jpeg) {
			t.Fatalf("legacy cover compat chain failed: %v", err)
		}
	}
}
