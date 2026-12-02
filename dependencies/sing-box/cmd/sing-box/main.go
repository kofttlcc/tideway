//go:build !generate

package main

import (
	"github.com/sagernet/sing-box/cmd/singboxcli"
	"github.com/sagernet/sing-box/log"
)

func main() {
	if err := singboxcli.ExecuteOSArgs(); err != nil {
		log.Fatal(err)
	}
}
