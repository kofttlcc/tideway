package ssmapi_test

import (
	"context"
	"testing"

	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/service/ssmapi"
	"github.com/sagernet/sing/common/json/badjson"
)

func TestNewServiceNilServers(t *testing.T) {
	logger := log.NewNOPFactory().Logger()
	options := option.SSMAPIServiceOptions{
		Servers: nil,
	}
	service, err := ssmapi.NewService(context.Background(), logger, "ssm-api", options)
	if service != nil {
		t.Fatal("expected nil service, got non-nil")
	}
	if err == nil {
		t.Fatal("expected error, got nil")
	}
	if err.Error() != "missing servers" {
		t.Fatalf("unexpected error: %v", err)
	}
}

func TestNewServiceEmptyServers(t *testing.T) {
	logger := log.NewNOPFactory().Logger()
	options := option.SSMAPIServiceOptions{
		Servers: &badjson.TypedMap[string, string]{},
	}
	service, err := ssmapi.NewService(context.Background(), logger, "ssm-api", options)
	if service != nil {
		t.Fatal("expected nil service, got non-nil")
	}
	if err == nil {
		t.Fatal("expected error, got nil")
	}
	if err.Error() != "missing servers" {
		t.Fatalf("unexpected error: %v", err)
	}
}
