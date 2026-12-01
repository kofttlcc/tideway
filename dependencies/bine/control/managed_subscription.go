package control

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
)

const managedEventQueueLimit = 32

type ManagedSubscriptionCloseReceipt struct {
	SenderJoined, ChannelClosed bool
	FirstError, CloseError error
}

// ManagedSubscription owns its sender and receive-only public Events channel.
// The controller reader only enqueues into a bounded private queue. It never
// blocks on a caller that has stopped consuming an event.
type ManagedSubscription struct {
	mu sync.Mutex
	controller *ManagedConn
	codes map[EventCode]struct{}
	queue chan Event
	events chan Event
	stop chan struct{}
	done chan struct{}
	closing, channelClosed bool
	firstError, closeError error
	closeStarted bool
	firstCloseWaitError error
	remoteCloseDone chan struct{}
}

func (s *ManagedSubscription) Events() <-chan Event { return s.events }

func (s *ManagedSubscription) stopSending(first error) {
	s.mu.Lock()
	if first != nil && s.firstError == nil { s.firstError = first }
	if !s.closing { s.closing = true; close(s.stop) }
	s.mu.Unlock()
}

func (s *ManagedSubscription) rememberUndelivered(count int) {
	if count == 0 { return }
	err := fmt.Errorf("managed event subscription stopped with %d undelivered event(s)", count)
	s.mu.Lock()
	if s.firstError == nil { s.firstError = err } else { s.closeError = combineManagedErrors(s.closeError, err) }
	s.mu.Unlock()
}

func (s *ManagedSubscription) sendEvents() {
	defer func() {
		// This is the only sender and the only channel closer. No send may run
		// after this return boundary, including when an external Close timed out.
		s.mu.Lock(); close(s.events); s.channelClosed = true; s.mu.Unlock()
		s.controller.subscriptionReturned(s)
	}()
	for {
		select {
		case <-s.stop:
			s.rememberUndelivered(len(s.queue)); return
		case event := <-s.queue:
			select {
			case s.events <- event:
			case <-s.stop:
				s.rememberUndelivered(1 + len(s.queue)); return
			}
		}
	}
}

func (s *ManagedSubscription) enqueue(event Event) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closing { return nil }
	select {
	case s.queue <- event:
		return nil
	default:
		err := errors.New("managed event subscription queue exceeded 32 events; controller must stop")
		if s.firstError == nil { s.firstError = err }
		s.closing = true; close(s.stop)
		return err
	}
}

func (c *ManagedConn) dispatchEvent(response *Response) error {
	code, data, dataArray := eventResponseFields(response)
	eventCode := EventCode(code)
	event := ParseEvent(eventCode, data, dataArray)
	if event == nil { return errors.New("managed controller could not decode its event") }
	c.mu.Lock()
	if c.closing { c.mu.Unlock(); return nil }
	subscriptions := make([]*ManagedSubscription, 0, len(c.subscriptions))
	for subscription := range c.subscriptions {
		if _, matches := subscription.codes[eventCode]; matches { subscriptions = append(subscriptions, subscription) }
	}
	c.mu.Unlock()
	for _, subscription := range subscriptions {
		if err := subscription.enqueue(event); err != nil { return err }
	}
	return nil
}

func (c *ManagedConn) subscriptionReturned(subscription *ManagedSubscription) {
	subscription.mu.Lock()
	first, cleanup := subscription.firstError, subscription.closeError
	subscription.mu.Unlock()
	c.mu.Lock()
	delete(c.subscriptions, subscription)
	delete(c.ownedSubscriptions, subscription)
	if first != nil {
		if c.firstError == nil { c.firstError = first } else { c.subscriptionCloseError = combineManagedErrors(c.subscriptionCloseError, first) }
	}
	if cleanup != nil { c.subscriptionCloseError = combineManagedErrors(c.subscriptionCloseError, cleanup) }
	select { case c.subscriptionChange <- struct{}{}: default: }
	// Finish original accounting before publishing the sender's return. The
	// controller receipt holds this same lock when inspecting its owners.
	close(subscription.done)
	c.mu.Unlock()
}

func (c *ManagedConn) eventCommandLocked() string {
	codes := make(map[string]struct{})
	for subscription := range c.subscriptions {
		for code := range subscription.codes { codes[string(code)] = struct{}{} }
	}
	ordered := make([]string, 0, len(codes))
	for code := range codes { ordered = append(ordered, code) }
	sort.Strings(ordered)
	command := "SETEVENTS"
	if len(ordered) != 0 { command += " " + strings.Join(ordered, " ") }
	return command
}

func (c *ManagedConn) acquireSubscriptionGate(ctx context.Context) error {
	select {
	case <-ctx.Done(): return ctx.Err()
	case <-c.stop:
		c.mu.Lock(); err := c.closedErrorLocked(); c.mu.Unlock(); return err
	case <-c.subscriptionGate: return nil
	}
}

// Subscribe can return an acquired owner together with an error. Callers must
// retain it before inspecting the error. It is already registered for cleanup
// before SETEVENTS can write or the first event can be received.
func (c *ManagedConn) Subscribe(ctx context.Context, codes ...EventCode) (*ManagedSubscription, error) {
	ctx = managedContext(ctx)
	if err := ctx.Err(); err != nil { return nil, err }
	selected := make(map[EventCode]struct{})
	for _, code := range codes {
		if code == "" || strings.ContainsAny(string(code), " \t\r\n\x00") || code == EventCodeUnrecognized {
			return nil, errors.New("managed subscription requires explicit Tor event codes")
		}
		selected[code] = struct{}{}
	}
	if len(selected) == 0 { return nil, errors.New("managed subscription has no event codes") }
	if err := c.acquireSubscriptionGate(ctx); err != nil { return nil, err }
	defer func() { c.subscriptionGate <- struct{}{} }()
	c.mu.Lock()
	if c.closing || c.terminalAcknowledged { err := c.closedErrorLocked(); c.mu.Unlock(); return nil, err }
	subscription := &ManagedSubscription{
		controller: c, codes: selected, queue: make(chan Event, managedEventQueueLimit),
		events: make(chan Event), stop: make(chan struct{}), done: make(chan struct{}),
		remoteCloseDone: make(chan struct{}),
	}
	c.subscriptions[subscription] = struct{}{}
	c.ownedSubscriptions[subscription] = struct{}{}
	command := c.eventCommandLocked()
	c.mu.Unlock()
	go subscription.sendEvents()
	_, err := c.Request(ctx, "%s", command)
	if err != nil {
		c.mu.Lock(); delete(c.subscriptions, subscription); c.mu.Unlock()
		subscription.stopSending(err)
		// No second SETEVENTS request after an unknown first dispatch. The
		// original pending command remains owned by this same controller.
		return subscription, err
	}
	return subscription, nil
}

func (s *ManagedSubscription) closeReceipt() ManagedSubscriptionCloseReceipt {
	s.mu.Lock()
	defer s.mu.Unlock()
	return ManagedSubscriptionCloseReceipt{
		SenderJoined: managedDone(s.done), ChannelClosed: s.channelClosed,
		FirstError: s.firstError, CloseError: s.closeError,
	}
}

func (s *ManagedSubscription) remoteClose(ctx context.Context) error {
	c := s.controller
	if err := c.acquireSubscriptionGate(ctx); err != nil {
		c.mu.Lock(); closing := c.closing || c.terminalAcknowledged; delete(c.subscriptions, s); c.mu.Unlock()
		if closing { return nil } // Socket owner terminates all remote interest.
		return err
	}
	defer func() { c.subscriptionGate <- struct{}{} }()
	c.mu.Lock()
	delete(c.subscriptions, s)
	closing := c.closing || c.terminalAcknowledged
	command := c.eventCommandLocked()
	c.mu.Unlock()
	if closing { return nil }
	_, err := c.Request(ctx, "%s", command)
	return err
}

func (s *ManagedSubscription) Close(ctx context.Context) (ManagedSubscriptionCloseReceipt, error) {
	ctx = managedContext(ctx)
	s.stopSending(nil)
	s.mu.Lock()
	firstCall := !s.closeStarted
	if firstCall { s.closeStarted = true }
	s.mu.Unlock()
	if firstCall {
		// Register an already-entered unsubscribe before controller Close can
		// publish a stable aggregate. Once it is closing, no new unsubscribe
		// may dispatch, and socket termination owns remote interest instead.
		s.controller.mu.Lock()
		remote := !s.controller.closing && !s.controller.terminalAcknowledged
		if remote { s.controller.subscriptionClosers++ }
		s.controller.mu.Unlock()
		var err error
		if remote { err = s.remoteClose(ctx) }
		s.mu.Lock(); if err != nil { s.closeError = combineManagedErrors(s.closeError, err) }; s.mu.Unlock()
		s.controller.mu.Lock()
		if err != nil { s.controller.subscriptionCloseError = combineManagedErrors(s.controller.subscriptionCloseError, err) }
		if remote { s.controller.subscriptionClosers-- }
		select { case s.controller.subscriptionChange <- struct{}{}: default: }
		close(s.remoteCloseDone)
		s.controller.mu.Unlock()
	}
	var waitError error
	for _, done := range []<-chan struct{}{s.remoteCloseDone, s.done} {
		if err := waitManaged(ctx, done); err != nil { waitError = err; break }
	}
	if waitError != nil {
		s.mu.Lock()
		if s.firstCloseWaitError == nil { s.firstCloseWaitError = waitError }
		s.mu.Unlock()
	}
	receipt := s.closeReceipt()
	return receipt, combineManagedErrors(receipt.FirstError, receipt.CloseError, waitError)
}
