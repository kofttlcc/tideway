//go:build darwin && cgo

package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestRunCheckValidAndInvalidConfigs(t *testing.T) {
	dir := t.TempDir()
	validPath := filepath.Join(dir, "valid.json")
	validConfig := `{
  "log": { "disabled": true },
  "inbounds": [
    { "type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 0 }
  ],
  "outbounds": [
    { "type": "direct", "tag": "direct" }
  ],
  "route": { "final": "direct" }
}`
	if err := os.WriteFile(validPath, []byte(validConfig), 0o600); err != nil {
		t.Fatalf("write valid config: %v", err)
	}
	if err := runCheck(validPath, dir); err != nil {
		t.Fatalf("expected valid config to pass runCheck, got: %v", err)
	}

	invalidPath := filepath.Join(dir, "invalid.json")
	if err := os.WriteFile(invalidPath, []byte(`{"log":{"level":"not-a-valid-level"}}`), 0o600); err != nil {
		t.Fatalf("write invalid config: %v", err)
	}
	if err := runCheck(invalidPath, dir); err == nil {
		t.Fatalf("expected invalid config to fail runCheck")
	}

	if err := runCheck(filepath.Join(dir, "missing.json"), dir); err == nil {
		t.Fatalf("expected missing config file to fail runCheck")
	}
}
