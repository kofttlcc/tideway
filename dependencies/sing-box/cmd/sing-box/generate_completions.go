//go:build generate && generate_completions

package main

import (
	"github.com/sagernet/sing-box/cmd/singboxcli"
	"github.com/sagernet/sing-box/log"
)

func main() {
	err := generateCompletions()
	if err != nil {
		log.Fatal(err)
	}
}

func generateCompletions() error {
	root := singboxcli.RootCommand()
	err := root.GenBashCompletionFile("release/completions/sing-box.bash")
	if err != nil {
		return err
	}
	err = root.GenFishCompletionFile("release/completions/sing-box.fish", true)
	if err != nil {
		return err
	}
	err = root.GenZshCompletionFile("release/completions/sing-box.zsh")
	if err != nil {
		return err
	}
	return nil
}
