#!/usr/bin/env python3
"""Replace miss-fallback cooldown with bounded context-aware observation on each lookup."""
import difflib,hashlib,json
from acquire import BUILD,EVIDENCE,write
from prepare_stun import replace_once

def refine(corrected):
 p=corrected/'common/process/searcher_darwin_libproc.go';text=p.read_text()
 text=replace_once(text,'\t"sync"\n','\t"context"\n\tN "github.com/sagernet/sing/common/network"\n')
 text=replace_once(text,'var libprocScanLock sync.Mutex\nvar libprocNextScan time.Time','var libprocScanGate = make(chan struct{}, 1)\nvar libprocWaitSlots = make(chan struct{}, 16)')
 text=replace_once(text,'func findDarwinLibprocOwner(network string,','func findDarwinLibprocOwner(ctx context.Context, network string,')
 text=replace_once(text,'\tif (network != "tcp"', '\tnetwork = N.NetworkName(network)\n\tif (network != "tcp"')
 before='''\tif !libprocScanLock.TryLock() {
\t\treturn nil, ErrNotFound
\t}
\tdefer libprocScanLock.Unlock()
\tif time.Now().Before(libprocNextScan) {
\t\treturn nil, ErrNotFound
\t}
\t// At most ten scans per second, and a pause after expensive scans.
\tdefer func() { libprocNextScan = time.Now().Add(100 * time.Millisecond) }()
'''
 after='''\t// Every lookup validates live uniqueness/generation. A miss-only cooldown
\t// would falsely reject ordinary consecutive flows after cache bypass.
\tselect {
\tcase libprocWaitSlots <- struct{}{}:
\t\tdefer func() { <-libprocWaitSlots }()
\tdefault:
\t\treturn nil, ErrNotFound
\t}
\tstarted := time.Now()
\ttimer := time.NewTimer(100 * time.Millisecond)
\tdefer timer.Stop()
\tselect {
\tcase libprocScanGate <- struct{}{}:
\t\tdefer func() { <-libprocScanGate }()
\tcase <-ctx.Done():
\t\treturn nil, ctx.Err()
\tcase <-timer.C:
\t\treturn nil, ErrNotFound
\t}
\tremaining := time.Until(started.Add(100 * time.Millisecond))
\tif remaining <= 0 || ctx.Err() != nil {
\t\treturn nil, ErrNotFound
\t}
'''
 text=replace_once(text,before,after);text=replace_once(text,'\tvar q C.tideway_socket_query\n','\tvar q C.tideway_socket_query\n\tq.budget_ns = C.uint64_t(remaining)\n')
 text=replace_once(text,'\treturn &adapter.ConnectionOwner{UserId:', '\tif err := ctx.Err(); err != nil {\n\t\treturn nil, err\n\t}\n\treturn &adapter.ConnectionOwner{UserId:');text=text.replace('// No extra cache. Concurrent misses fail closed instead of queuing scans.','// One in-flight scan, at most sixteen waiters, and a total 100 ms lookup budget.');p.write_text(text)
 p=corrected/'common/process/searcher_darwin_libproc_nocgo.go';text=p.read_text();text=replace_once(text,'import (\n','import (\n\t"context"\n');text=replace_once(text,'func findDarwinLibprocOwner(network string,','func findDarwinLibprocOwner(ctx context.Context, network string,');p.write_text(text)
 p=corrected/'common/process/searcher_darwin_shared.go';text=p.read_text();text=replace_once(text,'import (\n','import (\n\t"context"\n');text=replace_once(text,'return findDarwinLibprocOwner(N.NetworkName(network),','return findDarwinLibprocOwner(context.Background(), N.NetworkName(network),');p.write_text(text)
 p=corrected/'common/process/searcher_darwin.go';text=p.read_text();text=replace_once(text,'return FindDarwinConnectionOwner(network, source, destination)','return findDarwinLibprocOwner(ctx, network, source, destination)');p.write_text(text)
 p=corrected/'common/process/socket_owner.h';text=p.read_text();text=replace_once(text,'unsigned char local[16], remote[16];','unsigned char local[16], remote[16]; uint64_t budget_ns;');p.write_text(text)
 p=corrected/'common/process/socket_owner.c';text=p.read_text();text=replace_once(text,'uint64_t deadline=start+SCAN_NS;', 'uint64_t deadline=start+SCAN_NS;if(query->budget_ns && query->budget_ns<SCAN_NS)deadline=start+query->budget_ns;');p.write_text(text)

def main():
 old=EVIDENCE/'patches/sing-box-1.14.2-libproc-validation.patch';history=EVIDENCE/'attempt-source/process-cooldown-1.patch';history.write_bytes(old.read_bytes());corrected=BUILD/'source/corrected';refine(corrected)
 original=BUILD/'source/unpatched';paths=['common/process/searcher_darwin_libproc.go','common/process/searcher_darwin_libproc_nocgo.go','common/process/socket_owner.c','common/process/socket_owner.h','common/process/searcher_darwin_shared.go','common/process/searcher_darwin.go','route/process_cache.go'];diff=''
 for rel in paths:
  before=(original/rel).read_text() if (original/rel).exists() else '';after=(corrected/rel).read_text();diff+=''.join(difflib.unified_diff(before.splitlines(True),after.splitlines(True),fromfile='a/'+rel if before else '/dev/null',tofile='b/'+rel))
 old.write_text(diff);write(EVIDENCE/'process-budget-refinement.json',{'failure':'burst-c97b21c5-3b24-4c89-af85-168a2dc14545: 20/24 ordinary consecutive process lookups unknown from inherited 100ms miss cooldown','correction':'context-aware bounded serialization; at most one live observer,16 active/waiting lookups,100ms total queue+scan budget; no stale positive cache','patchSHA256':hashlib.sha256(diff.encode()).hexdigest(),'publicSignaturesChanged':False,'oldFailurePreserved':True})

if __name__=='__main__':main()
