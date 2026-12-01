"""T0 requested bounded Go1.26.8 textproto/fmt and Bine escaping source audit."""
from acquire import pin,acquire_files
from common import *
if __name__=='__main__':
 lock=read(OUT/'dependency-lock.json')
 if 'go-stdlib' not in lock['repositories']:
  commit,tree=pin('go-stdlib','golang/go','go1.26.8')
  lock['repositories']['go-stdlib']={'github_repository':'golang/go','ref':'go1.26.8','commit':commit,'module':'Go standard library','fixed_version_evidence':'Candidate toolchain go1.26.8 retained from accepted A3; independent of Box go.mod minimum go1.25.5','purpose':'T0 requested literal-percent textproto/fmt source trace only'}
  save(OUT/'dependency-lock.json',lock)
 acquire_files('go-stdlib',['src/net/textproto/textproto.go','src/net/textproto/writer.go','src/fmt/print.go'])
 acquire_files('bine',['torutil/string.go'])
