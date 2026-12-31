package core

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sync"
	"time"
)

const diagnosticLogBytes = 10 * 1024 * 1024

type diagnosticEvent struct {
	HTTPStatus   int       `json:"httpStatus,omitempty"`
	Client       string    `json:"client,omitempty"`
	Protocol     string    `json:"protocol,omitempty"`
	CFRay        string    `json:"cfRay,omitempty"`
	ResponseType string    `json:"responseType,omitempty"`
	Time         time.Time `json:"time"`
	Level        string    `json:"level"`
	Event        string    `json:"event"`
	Source       string    `json:"source,omitempty"`
	DramaID      string    `json:"dramaId,omitempty"`
	Host         string    `json:"host,omitempty"`
	Message      string    `json:"message"`
}

type diagnosticLog struct {
	mu          sync.Mutex
	path        string
	limit       int64
	dirReady    bool
	warningOnce sync.Once
}

func newDiagnosticLog(directory string) *diagnosticLog {
	log := &diagnosticLog{path: filepath.Join(directory, "logs", "app.log"), limit: diagnosticLogBytes}
	// Older versions kept a second backup.
	if err := os.Remove(log.path + ".2"); err != nil && !errors.Is(err, os.ErrNotExist) {
		fmt.Fprintf(os.Stderr, "旧诊断日志清理失败：%v\n", PublicError(err))
	}
	return log
}

// setLimitMB 接入「设置 → 日志上限」。mb<=0 表示无上限；否则到达上限后
// 轮转并覆盖最早的一份（.1 备份），不会无限增长。
func (log *diagnosticLog) setLimitMB(mb int) {
	var limit int64
	if mb > 0 {
		limit = int64(mb) * 1024 * 1024
	}
	log.setLimitBytes(limit)
}

func (log *diagnosticLog) setLimitBytes(limit int64) {
	if limit < 0 {
		limit = 0
	}
	log.mu.Lock()
	defer log.mu.Unlock()
	log.limit = limit
	if limit <= 0 {
		return
	}
	if info, err := os.Stat(log.path); err == nil && info.Size() > limit {
		_ = trimDiagnosticLogTail(log.path, limit)
	}
	if info, err := os.Stat(log.path + ".1"); err == nil && info.Size() > limit {
		_ = os.Remove(log.path + ".1")
	}
}

// trimDiagnosticLogTail 保留文件最新的一段（跳过开头可能被截断的半行）。
func trimDiagnosticLogTail(path string, limit int64) error {
	info, err := os.Stat(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	if limit <= 0 || info.Size() <= limit {
		return nil
	}
	file, err := os.Open(path)
	if err != nil {
		return err
	}
	start := info.Size() - limit
	tail := make([]byte, limit)
	_, readErr := file.ReadAt(tail, start)
	_ = file.Close()
	if readErr != nil && !errors.Is(readErr, io.EOF) {
		return readErr
	}
	if index := bytes.IndexByte(tail, '\n'); index >= 0 && index+1 < len(tail) {
		tail = tail[index+1:]
	}
	temporary := path + ".trim"
	if err := os.WriteFile(temporary, tail, 0600); err != nil {
		return err
	}
	return os.Rename(temporary, path)
}

func (log *diagnosticLog) write(event diagnosticEvent) error {
	event.Time = time.Now()
	if event.Level == "" {
		event.Level = "error"
	}
	data, err := json.Marshal(event)
	if err != nil {
		return err
	}
	data = append(data, '\n')
	log.mu.Lock()
	defer log.mu.Unlock()
	if log.limit > 0 && int64(len(data)) > log.limit {
		return errors.New("单条诊断日志过大")
	}
	if !log.dirReady {
		if err := os.MkdirAll(filepath.Dir(log.path), 0700); err != nil {
			return err
		}
		log.dirReady = true
	}
	info, err := os.Stat(log.path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if log.limit > 0 && info != nil && info.Size()+int64(len(data)) > log.limit {
		backup := log.path + ".1"
		if err := os.Remove(backup); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		if err := os.Rename(log.path, backup); err != nil {
			return err
		}
	}
	file, err := os.OpenFile(log.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return err
	}
	_, writeErr := file.Write(data)
	return errors.Join(writeErr, file.Close())
}

func (downloader *Downloader) recordDiagnostic(event diagnosticEvent) {
	if downloader == nil || downloader.diagnostics == nil {
		return
	}
	if downloader.incognitoMode() == "all" ||
		(event.Source != "" && downloader.isIncognito(event.Source)) ||
		(event.DramaID != "" && downloader.isIncognito(nativeDramaSource(event.DramaID))) {
		return
	}
	event.Message = Truncate(redactErrorString(event.Message), 4096)
	if err := downloader.diagnostics.write(event); err != nil {
		downloader.diagnostics.warningOnce.Do(func() {
			fmt.Fprintf(os.Stderr, "诊断日志保存失败：%v\n", PublicError(err))
		})
	}
}
