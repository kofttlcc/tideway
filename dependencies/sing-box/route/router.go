package route

import (
	"context"
	"os"
	"runtime"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/common/taskmonitor"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	R "github.com/sagernet/sing-box/route/rule"
	"github.com/sagernet/sing/common"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/task"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/contrab/freelru"
	"github.com/sagernet/sing/contrab/maphash"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/pause"
)

var _ adapter.Router = (*Router)(nil)

type ruleSetCallbackRegistration struct {
	ruleSet adapter.RuleSet
	element *list.Element[adapter.RuleSetUpdateCallback]
}

type Router struct {
	ctx                      context.Context
	logger                   log.ContextLogger
	inbound                  adapter.InboundManager
	outbound                 adapter.OutboundManager
	dns                      adapter.DNSRouter
	dnsTransport             adapter.DNSTransportManager
	connection               adapter.ConnectionManager
	network                  adapter.NetworkManager
	httpClientManager        adapter.HTTPClientManager
	rules                    []adapter.Rule
	needFindProcess          bool
	hasRouteProcessRule      bool
	hasDNSProcessRule        bool
	needFindRouteRuleProcess atomic.Bool
	needFindDNSProcess       atomic.Bool
	routeRuleSetTags         map[string]struct{}
	dnsRuleSetTags           map[string]struct{}
	ruleSetCallbacks         []ruleSetCallbackRegistration
	needFindNeighbor         bool
	leaseFiles               []string
	ruleSets                 []adapter.RuleSet
	ruleSetMap               map[string]adapter.RuleSet
	ruleSetUpdater           *R.RuleSetUpdater
	processSearcher          process.Searcher
	processCache             *freelru.Cache[processCacheKey, processCacheEntry]
	neighborResolver         adapter.NeighborResolver
	pauseManager             pause.Manager
	trackers                 []adapter.ConnectionTracker
	platformInterface        adapter.PlatformInterface
	started                  bool
}

func NewRouter(ctx context.Context, logFactory log.Factory, options option.RouteOptions, dnsOptions option.DNSOptions) *Router {
	hasRouteProcessRule := hasRule(options.Rules, isProcessRule)
	hasDNSProcessRule := hasDNSRule(dnsOptions.Rules, isProcessDNSRule)
	router := &Router{
		ctx:                 ctx,
		logger:              logFactory.NewLogger("router"),
		inbound:             service.FromContext[adapter.InboundManager](ctx),
		outbound:            service.FromContext[adapter.OutboundManager](ctx),
		dns:                 service.FromContext[adapter.DNSRouter](ctx),
		dnsTransport:        service.FromContext[adapter.DNSTransportManager](ctx),
		connection:          service.FromContext[adapter.ConnectionManager](ctx),
		network:             service.FromContext[adapter.NetworkManager](ctx),
		httpClientManager:   service.FromContext[adapter.HTTPClientManager](ctx),
		rules:               make([]adapter.Rule, 0, len(options.Rules)),
		ruleSetMap:          make(map[string]adapter.RuleSet),
		needFindProcess:     hasRouteProcessRule || hasDNSProcessRule || options.FindProcess,
		hasRouteProcessRule: hasRouteProcessRule,
		hasDNSProcessRule:   hasDNSProcessRule,
		routeRuleSetTags:    collectRouteRuleSetTags(options.Rules),
		dnsRuleSetTags:      collectDNSRuleSetTags(dnsOptions.Rules),
		needFindNeighbor:    hasRule(options.Rules, isNeighborRule) || hasDNSRule(dnsOptions.Rules, isNeighborDNSRule) || hasLocalNeighborDNSServer(dnsOptions.Servers) || options.FindNeighbor,
		leaseFiles:          options.DHCPLeaseFiles,
		pauseManager:        service.FromContext[pause.Manager](ctx),
		platformInterface:   service.FromContext[adapter.PlatformInterface](ctx),
	}
	router.needFindRouteRuleProcess.Store(hasRouteProcessRule)
	router.needFindDNSProcess.Store(hasDNSProcessRule)
	return router
}

func (r *Router) Initialize(rules []option.Rule, ruleSets []option.RuleSet) error {
	for i, options := range rules {
		err := R.ValidateNoNestedRuleActions(options)
		if err != nil {
			return E.Cause(err, "parse rule[", i, "]")
		}
		rule, err := R.NewRule(r.ctx, r.logger, options, false)
		if err != nil {
			return E.Cause(err, "parse rule[", i, "]")
		}
		r.rules = append(r.rules, rule)
	}
	for i, options := range ruleSets {
		for _, tag := range options.Tag {
			if _, exists := r.ruleSetMap[tag]; exists {
				return E.New("duplicate rule-set tag: ", tag)
			}
			ruleSet, err := R.NewRuleSet(r.ctx, r.logger, tag, options)
			if err != nil {
				return E.Cause(err, "parse rule-set[", i, "]")
			}
			r.ruleSets = append(r.ruleSets, ruleSet)
			r.ruleSetMap[tag] = ruleSet
		}
	}
	return nil
}

func (r *Router) Start(stage adapter.StartStage) error {
	monitor := taskmonitor.New(r.logger, C.StartTimeout)
	switch stage {
	case adapter.StartStateInitialize:
		if r.needFindNeighbor {
			if r.platformInterface != nil && r.platformInterface.UsePlatformNeighborResolver() {
				monitor.Start("initialize neighbor resolver")
				resolver := newPlatformNeighborResolver(r.logger, r.platformInterface)
				err := resolver.Start()
				monitor.Finish()
				if err != nil {
					r.logger.Error(E.Cause(err, "start neighbor resolver"))
				} else {
					r.neighborResolver = resolver
				}
			} else {
				monitor.Start("initialize neighbor resolver")
				resolver, err := newNeighborResolver(r.logger, r.leaseFiles)
				monitor.Finish()
				if err != nil {
					if err != os.ErrInvalid {
						r.logger.Error(E.Cause(err, "create neighbor resolver"))
					}
				} else {
					err = resolver.Start()
					if err != nil {
						r.logger.Error(E.Cause(err, "start neighbor resolver"))
					} else {
						r.neighborResolver = resolver
					}
				}
			}
		}
	case adapter.StartStateStart:
		var startContext *adapter.HTTPStartContext
		if len(r.ruleSets) > 0 {
			monitor.Start("initialize rule-set")
			startContext = adapter.NewHTTPStartContext()
			var ruleSetStartGroup task.Group
			for i, ruleSet := range r.ruleSets {
				ruleSetInPlace := ruleSet
				ruleSetStartGroup.Append0(func(ctx context.Context) error {
					err := ruleSetInPlace.StartContext(ctx, startContext)
					if err != nil {
						return E.Cause(err, "initialize rule-set[", i, "]")
					}
					return nil
				})
			}
			ruleSetStartGroup.Concurrency(5)
			ruleSetStartGroup.FastFail()
			err := ruleSetStartGroup.Run(r.ctx)
			monitor.Finish()
			if err != nil {
				return err
			}
		}
		if startContext != nil {
			startContext.Close()
		}
		r.ruleSetUpdater = R.NewRuleSetUpdater(r.ctx, r.ruleSets)
		r.network.Initialize(r.ruleSets)
		needFindProcess := r.needFindProcess
		for _, ruleSet := range r.ruleSets {
			metadata := ruleSet.Metadata()
			if metadata.ContainsProcessRule {
				needFindProcess = true
			}
			_, usedByDNS := r.dnsRuleSetTags[ruleSet.Name()]
			_, usedByRoute := r.routeRuleSetTags[ruleSet.Name()]
			if usedByDNS || usedByRoute {
				element := ruleSet.RegisterCallback(func(_ adapter.RuleSet) {
					r.refreshRuleSetProcessFlags()
				})
				if element != nil {
					r.ruleSetCallbacks = append(r.ruleSetCallbacks, ruleSetCallbackRegistration{
						ruleSet: ruleSet,
						element: element,
					})
				}
			}
		}
		if C.IsAndroid && r.platformInterface != nil {
			needFindProcess = true
		}
		r.needFindProcess = needFindProcess
		r.refreshRuleSetProcessFlags()
		if needFindProcess {
			if r.platformInterface != nil && r.platformInterface.UsePlatformConnectionOwnerFinder() {
				r.processSearcher = newPlatformSearcher(r.platformInterface)
			} else {
				monitor.Start("initialize process searcher")
				searcher, err := process.NewSearcher(process.Config{
					Logger:         r.logger,
					PackageManager: r.network.PackageManager(),
				})
				monitor.Finish()
				if err != nil {
					if err != os.ErrInvalid {
						r.logger.Warn(E.Cause(err, "create process searcher"))
					}
				} else {
					r.processSearcher = searcher
				}
			}
		}
		if r.processSearcher != nil {
			processCache := common.Must1(freelru.New[processCacheKey, processCacheEntry](256, maphash.NewHasher[processCacheKey]().Hash32, true))
			processCache.SetLifetime(200 * time.Millisecond)
			r.processCache = processCache
		}
	case adapter.StartStatePostStart:
		for i, rule := range r.rules {
			monitor.Start("initialize rule[", i, "]")
			err := rule.Start()
			monitor.Finish()
			if err != nil {
				return E.Cause(err, "initialize rule[", i, "]")
			}
		}
		if r.ruleSetUpdater != nil {
			r.ruleSetUpdater.Start()
		}
		r.started = true
		return nil
	case adapter.StartStateStarted:
		for _, ruleSet := range r.ruleSets {
			ruleSet.Cleanup()
		}
		runtime.GC()
	}
	return nil
}

func (r *Router) Close() error {
	monitor := taskmonitor.New(r.logger, C.StopTimeout)
	var err error
	if r.neighborResolver != nil {
		monitor.Start("close neighbor resolver")
		err = E.Append(err, r.neighborResolver.Close(), func(closeErr error) error {
			return E.Cause(closeErr, "close neighbor resolver")
		})
		monitor.Finish()
	}
	for i, rule := range r.rules {
		monitor.Start("close rule[", i, "]")
		err = E.Append(err, rule.Close(), func(err error) error {
			return E.Cause(err, "close rule[", i, "]")
		})
		monitor.Finish()
	}
	if r.ruleSetUpdater != nil {
		monitor.Start("close rule-set updater")
		err = E.Append(err, r.ruleSetUpdater.Close(), func(err error) error {
			return E.Cause(err, "close rule-set updater")
		})
		monitor.Finish()
	}
	for _, reg := range r.ruleSetCallbacks {
		reg.ruleSet.UnregisterCallback(reg.element)
	}
	r.ruleSetCallbacks = nil
	for i, ruleSet := range r.ruleSets {
		monitor.Start("close rule-set[", i, "]")
		err = E.Append(err, ruleSet.Close(), func(err error) error {
			return E.Cause(err, "close rule-set[", i, "]")
		})
		monitor.Finish()
	}
	if r.processSearcher != nil {
		monitor.Start("close process searcher")
		err = E.Append(err, r.processSearcher.Close(), func(err error) error {
			return E.Cause(err, "close process searcher")
		})
		monitor.Finish()
	}
	return err
}

func (r *Router) RuleSet(tag string) (adapter.RuleSet, bool) {
	ruleSet, loaded := r.ruleSetMap[tag]
	return ruleSet, loaded
}

func (r *Router) Rules() []adapter.Rule {
	return r.rules
}

func (r *Router) AppendTracker(tracker adapter.ConnectionTracker) {
	r.trackers = append(r.trackers, tracker)
}

func (r *Router) NeedFindProcess() bool {
	return r.needFindProcess
}

func (r *Router) NeedFindDNSProcess() bool {
	return r.needFindDNSProcess.Load()
}

func (r *Router) refreshRuleSetProcessFlags() {
	needDNS := r.hasDNSProcessRule
	if !needDNS {
		for tag := range r.dnsRuleSetTags {
			if ruleSet, ok := r.ruleSetMap[tag]; ok && ruleSet.Metadata().ContainsProcessRule {
				needDNS = true
				break
			}
		}
	}
	r.needFindDNSProcess.Store(needDNS)

	needRoute := r.hasRouteProcessRule
	if !needRoute {
		for tag := range r.routeRuleSetTags {
			if ruleSet, ok := r.ruleSetMap[tag]; ok && ruleSet.Metadata().ContainsProcessRule {
				needRoute = true
				break
			}
		}
	}
	r.needFindRouteRuleProcess.Store(needRoute)
}

func collectRouteRuleSetTags(rules []option.Rule) map[string]struct{} {
	var tags map[string]struct{}
	var walk func([]option.Rule)
	walk = func(ruleList []option.Rule) {
		for _, rule := range ruleList {
			switch rule.Type {
			case "", C.RuleTypeDefault:
				for _, tag := range rule.DefaultOptions.RuleSet {
					if tags == nil {
						tags = make(map[string]struct{})
					}
					tags[tag] = struct{}{}
				}
			case C.RuleTypeLogical:
				walk(rule.LogicalOptions.Rules)
			}
		}
	}
	walk(rules)
	return tags
}

func collectDNSRuleSetTags(rules []option.DNSRule) map[string]struct{} {
	var tags map[string]struct{}
	var walk func([]option.DNSRule)
	walk = func(ruleList []option.DNSRule) {
		for _, rule := range ruleList {
			switch rule.Type {
			case "", C.RuleTypeDefault:
				for _, tag := range rule.DefaultOptions.RuleSet {
					if tags == nil {
						tags = make(map[string]struct{})
					}
					tags[tag] = struct{}{}
				}
			case C.RuleTypeLogical:
				walk(rule.LogicalOptions.Rules)
			}
		}
	}
	walk(rules)
	return tags
}

func (r *Router) NeedFindNeighbor() bool {
	return r.needFindNeighbor
}

func (r *Router) NeighborResolver() adapter.NeighborResolver {
	return r.neighborResolver
}

func (r *Router) ResetNetwork() {
	r.httpClientManager.ResetNetwork()
	r.dns.ResetNetwork()
	if r.processCache != nil {
		r.processCache.Purge()
	}
	if r.processSearcher != nil {
		r.processSearcher.ResetCache()
	}
}
