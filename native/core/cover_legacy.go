package core

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
)

// 旧版备份恢复出来的模块可能来自接口 1 时代：清单没有声明
// coverDecrypt，模块也没有导出解码规则，但图片本身仍是这些固定格式的
// 密文。这里保留原生兼容解码，和旧版内置引擎保持互通；只有解出来的
// 字节确实是图片时才接受，不会把普通响应误当封面。

// 旧版“data:image/...;base64”文本整体用单字节 XOR（如 0x12）混淆，
// 只需从开头固定的 data: 五个字节反推出掩码。
func nativeDecodeLegacyTextXOR(data []byte) ([]byte, bool) {
	if len(data) < 16 {
		return nil, false
	}
	mask := data[0] ^ 'd'
	for index, want := range []byte("data:") {
		if data[index]^mask != want {
			return nil, false
		}
	}
	return nativeDecodeTextXORWithMask(data, []byte{mask}, coverDecryptDefaultText)
}

// 野果等早期模块封面：整段 AES-128-CBC + PKCS#7，部分响应带
// OpenSSL 的 Salted__ 前缀（前 16 字节不参与解密）。
func nativeDecodeLegacyAESCBC(data []byte) ([]byte, bool) {
	encrypted := data
	if bytes.HasPrefix(encrypted, []byte("Salted__")) && len(encrypted) > 16 {
		encrypted = encrypted[16:]
	}
	if len(encrypted) == 0 || len(encrypted)%aes.BlockSize != 0 {
		return nil, false
	}
	block, err := aes.NewCipher([]byte("f5d965df75336270"))
	if err != nil {
		return nil, false
	}
	plain := make([]byte, len(encrypted))
	copy(plain, encrypted)
	cipher.NewCBCDecrypter(block, []byte("97b60394abc2fbe1")).CryptBlocks(plain, plain)
	if unpadded, err := Pkcs7Unpad(plain, aes.BlockSize); err == nil {
		plain = unpadded
	}
	if !nativeIsCoverImage(plain) {
		return nil, false
	}
	return plain, true
}

// 更早的黄果封面：整段 AES-128-ECB（填充由原始长度决定）。
func nativeDecodeLegacyAESECB(data []byte) ([]byte, bool) {
	if len(data) == 0 || len(data)%aes.BlockSize != 0 {
		return nil, false
	}
	block, err := aes.NewCipher([]byte("525202f9149e061d"))
	if err != nil {
		return nil, false
	}
	var probe [256]byte
	probeLen := min(len(probe), len(data))
	for offset := 0; offset < probeLen; offset += aes.BlockSize {
		block.Decrypt(probe[offset:offset+aes.BlockSize], data[offset:offset+aes.BlockSize])
	}
	if !nativeIsCoverImage(probe[:probeLen]) {
		return nil, false
	}
	plain := make([]byte, len(data))
	copy(plain[:probeLen], probe[:probeLen])
	for offset := probeLen; offset < len(data); offset += aes.BlockSize {
		block.Decrypt(plain[offset:offset+aes.BlockSize], data[offset:offset+aes.BlockSize])
	}
	return plain, true
}

// 旧黄果另一批封面：明文图片前 100 字节用固定可打印口令轮转异或。
func nativeDecodeLegacyXOR(data []byte) ([]byte, bool) {
	key := []byte("2019ysapp7527")
	if len(data) == 0 {
		return nil, false
	}
	plain := append([]byte(nil), data...)
	for index := 0; index < min(100, len(plain)); index++ {
		plain[index] ^= key[index%len(key)]
	}
	if !nativeIsCoverImage(plain) {
		return nil, false
	}
	return plain, true
}
