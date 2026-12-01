"""Lexical review aids only: candidate hits never promote source M."""
import collections
import re
from common import BASE,A2,OUT,EVIDENCE,BUILD,read,save,sha,production

def main():
    ledger=read(A2/'M-follow-up-refined.json');symbols=sorted({r['symbol'] for g in ledger['groups'] for r in g['exact_gaps']})
    corpus=[]
    for root,repo in [(BASE/'upstream','sing-box'),(A2/'supplemental-source/sing-box','sing-box'),(OUT/'source','new-dependency')]:
        for path in sorted(root.rglob('*.go')):
            rel=str(path.relative_to(root))
            if not production(rel):continue
            data=path.read_bytes();corpus.append((repo,rel,path,data.decode().splitlines(),sha(data)))
    reports=[]
    for symbol in symbols:
        owner,field=symbol.rsplit('.',1);hits=[]
        pattern=re.compile(r'\.'+re.escape(field)+r'\b')
        for repo,rel,path,lines,hash_ in corpus:
            if rel.startswith(('option/','schema/')):continue
            for number,line in enumerate(lines,1):
                if pattern.search(line):hits.append({'repository':repo,'path':rel,'line':number,'text':line.strip(),'sha256':hash_})
        reports.append({'symbol':symbol,'lexical_candidates':hits,'M_source':None,'evidence_level':'lexical only; typed owner/conversion/context/effect review required'})
    save(BUILD/'discovery-candidates.json',{'symbols':len(symbols),'corpus_files':len(corpus),'reports':reports,'automatic_promotions':0})
    print(str(len(symbols))+' symbols / '+str(len(corpus))+' production files; lexical aid only')

if __name__=='__main__':main()
