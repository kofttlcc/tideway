//go:build darwin && cgo

package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"runtime/debug"

	C "github.com/sagernet/sing-box/constant"
	"local.xiliu/nativeworker/internal/platform"
	"local.xiliu/nativeworker/internal/session"
	"local.xiliu/nativeworker/internal/wire"
)

func configureWorkerMemoryPolicy() {
	if os.Getenv("GOGC") == "" {
		debug.SetGCPercent(30)
	}
	if os.Getenv("GOMEMLIMIT") == "" {
		debug.SetMemoryLimit(112 << 20)
	}
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "version" {
		printVersion()
		return
	}

	fs := flag.NewFlagSet("NativeCoreWorker", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	mode := fs.String("mode", "worker", "Execution mode: worker or check")
	channelFD := fs.Int("channel-fd", 3, "Inherited AF_UNIX control socket FD in worker mode")
	configPath := fs.String("config", "", "Configuration JSON file path (or '-' for stdin) in check mode")
	workingDir := fs.String("working-dir", "", "Optional sing-box working directory in check mode")
	showVersion := fs.Bool("version", false, "Print version and build metadata as JSON")
	if err := fs.Parse(os.Args[1:]); err != nil {
		os.Exit(64)
	}
	if fs.NArg() != 0 {
		fmt.Fprintln(os.Stderr, "NativeCoreWorker: unexpected positional arguments")
		os.Exit(64)
	}
	if *showVersion {
		printVersion()
		return
	}

	switch *mode {
	case "worker":
		configureWorkerMemoryPolicy()
		if *configPath != "" || *workingDir != "" {
			fmt.Fprintln(os.Stderr, "--config and --working-dir are only valid with --mode check")
			os.Exit(64)
		}
		channel, err := wire.InheritedChannelFD(*channelFD)
		if err != nil {
			fmt.Fprintf(os.Stderr, "channel setup failed: %v\n", err)
			os.Exit(1)
		}
		if err := wire.Serve(channel); err != nil {
			fmt.Fprintf(os.Stderr, "worker failed: %v\n", err)
			os.Exit(1)
		}
	case "check":
		if *configPath == "" {
			fmt.Fprintln(os.Stderr, "--config is required with --mode check")
			os.Exit(64)
		}
		if err := runCheck(*configPath, *workingDir); err != nil {
			fmt.Fprintf(os.Stderr, "check failed: %v\n", err)
			os.Exit(1)
		}
	default:
		fmt.Fprintf(os.Stderr, "unsupported --mode %q (expected worker or check)\n", *mode)
		os.Exit(64)
	}
}

func printVersion() {
	out := struct {
		Worker         string                  `json:"worker"`
		CoreVersion    string                  `json:"coreVersion"`
		CoreCommit     string                  `json:"coreCommit"`
		SourceMetadata platform.SourceMetadata `json:"sourceMetadata"`
		MetadataDigest string                  `json:"sourceMetadataDigest"`
	}{
		Worker:         "NativeCoreWorker",
		CoreVersion:    C.Version,
		CoreCommit:     platform.CoreCommit,
		SourceMetadata: platform.BuildMetadata(),
		MetadataDigest: platform.BuildMetadataDigest(),
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(out); err != nil {
		fmt.Fprintf(os.Stderr, "version output failed: %v\n", err)
		os.Exit(1)
	}
}

func runCheck(configPath, workingDir string) error {
	var (
		raw []byte
		err error
	)
	if configPath == "-" {
		raw, err = io.ReadAll(os.Stdin)
	} else {
		raw, err = os.ReadFile(configPath)
	}
	if err != nil {
		return err
	}
	engine := session.NewHeadless()
	digest, err := engine.Check(context.Background(), raw, workingDir)
	if err != nil {
		return err
	}
	out := struct {
		OK           bool   `json:"ok"`
		CoreVersion  string `json:"coreVersion"`
		SourceDigest string `json:"sourceDigest"`
	}{
		OK:           true,
		CoreVersion:  C.Version,
		SourceDigest: digest,
	}
	return json.NewEncoder(os.Stdout).Encode(out)
}
