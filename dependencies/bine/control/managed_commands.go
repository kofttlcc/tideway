package control

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"strings"
)

// Authenticate uses the original Tor data owner's exact cookie reader. The
// peer-provided COOKIEFILE is only a claim passed to that owner, never a path
// opened by this controller. Bytes are accepted only after its reader returned
// successfully, including the original file's first-close check.
func (c *ManagedConn) Authenticate(ctx context.Context, password string, readCookie func(string) ([]byte, error)) (err error) {
	ctx = managedContext(ctx)
	defer func() { c.remember(err) }()
	select {
	case <-ctx.Done(): return ctx.Err()
	case <-c.stop:
		c.mu.Lock(); err = c.closedErrorLocked(); c.mu.Unlock(); return err
	case <-c.authGate:
	}
	defer func() { c.authGate <- struct{}{} }()
	c.mu.Lock()
	if c.closing { err = c.closedErrorLocked(); c.mu.Unlock(); return err }
	authenticated := c.authenticated
	c.mu.Unlock()
	if authenticated { return nil }
	response, err := c.Request(ctx, "PROTOCOLINFO")
	if err != nil { return err }
	info, err := c.decoder.protocolInfoResponse(response)
	if err != nil { return err }
	var authBytes []byte
	if info.HasAuthMethod("NULL") {
		// Same explicit protocol method as legacy. This does not authorize
		// native effects, and does not cause a cookie file read.
	} else if info.HasAuthMethod("SAFECOOKIE") {
		if info.CookieFile == "" { return c.decoder.protoErr("Invalid (empty) COOKIEFILE") }
		if readCookie == nil { return errors.New("managed controller has no original cookie reader") }
		cookie, readErr := readCookie(info.CookieFile)
		if readErr != nil { return readErr }
		if len(cookie) != 32 { return c.decoder.protoErr("Invalid cookie file length: %d", len(cookie)) }
		var nonce [32]byte
		if _, err = rand.Read(nonce[:]); err != nil { return err }
		response, err = c.Request(ctx, "AUTHCHALLENGE %s %s", "SAFECOOKIE", hex.EncodeToString(nonce[:]))
		if err != nil { return err }
		authBytes, err = c.decoder.safeCookieAuthResponse(cookie, nonce, response.Reply)
		if err != nil { return err }
	} else if info.HasAuthMethod("HASHEDPASSWORD") {
		if password == "" { return c.decoder.protoErr("password auth needs a password") }
		authBytes = []byte(password)
	} else {
		return c.decoder.protoErr("No supported authentication methods")
	}
	if len(authBytes) == 0 { _, err = c.Request(ctx, "AUTHENTICATE")
	} else { _, err = c.Request(ctx, "AUTHENTICATE %s", hex.EncodeToString(authBytes)) }
	if err == nil { c.mu.Lock(); c.authenticated = true; c.mu.Unlock() }
	return err
}

func (c *ManagedConn) GetConf(ctx context.Context, keys ...string) (entries []*KeyVal, err error) {
	defer func() { c.remember(err) }()
	response, err := c.Request(ctx, "GETCONF %v", strings.Join(keys, " "))
	if err != nil { return nil, err }
	return configResponse(response)
}

func (c *ManagedConn) GetInfo(ctx context.Context, keys ...string) (entries []*KeyVal, err error) {
	defer func() { c.remember(err) }()
	response, err := c.Request(ctx, "GETINFO %v", strings.Join(keys, " "))
	if err != nil { return nil, err }
	return infoResponse(response)
}

func (c *ManagedConn) configure(ctx context.Context, command string, entries []*KeyVal) (err error) {
	defer func() { c.remember(err) }()
	for _, entry := range entries { if entry == nil { return errors.New("managed configuration entry is nil") } }
	_, err = c.Request(ctx, "%s", configCommand(command, entries))
	return err
}

func (c *ManagedConn) SetConf(ctx context.Context, entries ...*KeyVal) error {
	return c.configure(ctx, "SETCONF", entries)
}

func (c *ManagedConn) ResetConf(ctx context.Context, entries ...*KeyVal) error {
	return c.configure(ctx, "RESETCONF", entries)
}

func (c *ManagedConn) Signal(ctx context.Context, signal string) (err error) {
	defer func() { c.remember(err) }()
	if signal == "HALT" { _, err = c.request(ctx, true, "SIGNAL HALT")
	} else { _, err = c.Request(ctx, "SIGNAL %v", signal) }
	return err
}
