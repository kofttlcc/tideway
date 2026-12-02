//go:build darwin && cgo

package main

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"github.com/sagernet/sing-box/cmd/singboxcli"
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

func TestExtractCLIModeArgsAndCLISubcommands(t *testing.T) {
	cases := []struct {
		name     string
		args     []string
		wantArgs []string
		wantOK   bool
	}{
		{
			name:     "separate_mode_flag",
			args:     []string{"--mode", "cli", "version"},
			wantArgs: []string{"version"},
			wantOK:   true,
		},
		{
			name:     "equals_mode_flag",
			args:     []string{"--mode=cli", "generate", "uuid"},
			wantArgs: []string{"generate", "uuid"},
			wantOK:   true,
		},
		{
			name:     "passthrough_cobra_flags",
			args:     []string{"--mode", "cli", "--disable-color", "merge", "-c", "a.json"},
			wantArgs: []string{"--disable-color", "merge", "-c", "a.json"},
			wantOK:   true,
		},
		{
			name:   "worker_mode_not_intercepted",
			args:   []string{"--mode", "worker", "--channel-fd", "3"},
			wantOK: false,
		},
		{
			name:   "unknown_mode_not_intercepted",
			args:   []string{"--mode", "unknown"},
			wantOK: false,
		},
		{
			name:   "bare_version_not_intercepted",
			args:   []string{"version"},
			wantOK: false,
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, ok := extractCLIModeArgs(tc.args)
			if ok != tc.wantOK {
				t.Fatalf("extractCLIModeArgs(%v) ok=%v, want %v", tc.args, ok, tc.wantOK)
			}
			if !reflect.DeepEqual(got, tc.wantArgs) {
				t.Fatalf("extractCLIModeArgs(%v) args=%v, want %v", tc.args, got, tc.wantArgs)
			}
		})
	}

	if err := singboxcli.Execute([]string{"generate", "uuid"}); err != nil {
		t.Fatalf("singboxcli generate uuid failed: %v", err)
	}

	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "sample.json")
	if err := os.WriteFile(cfgPath, []byte(`{"log":{"disabled":true}}`), 0o600); err != nil {
		t.Fatalf("write sample config: %v", err)
	}
	if err := singboxcli.Execute([]string{"--disable-color", "format", "-c", cfgPath}); err != nil {
		t.Fatalf("singboxcli format failed: %v", err)
	}
}
