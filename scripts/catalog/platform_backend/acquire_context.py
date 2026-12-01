"""Two exact shared-context source files; never invoke their implementations."""
from common import *
from acquire import fetch
def main():
 baseline();commit='87c33f17688fe3dd80eeabef7c3f7a69152ccd42'
 for name,identity in [('service/context.go','0e991ec7e18038924f85fce747ef2bf2b6acdec3'),('service/registry.go','d9d09c33c6be98761c53c1b06abd87a9022ea78d')]:fetch('https://raw.githubusercontent.com/SagerNet/sing/'+commit+'/'+name,'source/sing/'+name,'production-source','precise shared registry/platform pointer check/start interference contract',identity)
 print('2 fixed service-context source files retained')
if __name__=='__main__':main()
