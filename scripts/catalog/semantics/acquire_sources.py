"""Fetch public production JSON codec source at the accepted dependency commit.

No documentation/examples, tests, keys, build, or upstream execution. Blob-match
each bounded response before saving under the new refinement scope.
"""
import concurrent.futures
import urllib.request
from common import BASE, REFINEMENT, EVIDENCE, SING_COMMIT, read, digest, blob_digest, immutable_bytes, encoded, now, save

def main():
    tree_path = BASE / 'dependency/sing-tree.json'
    tree = read(tree_path)
    assert tree['sha'] == SING_COMMIT and not tree.get('truncated')
    selected = [e for e in tree['tree'] if e['type'] == 'blob' and
                e['path'].startswith('common/json/') and e['path'].endswith('.go') and '_test' not in e['path']]
    assert len(selected) == 31
    immutable_bytes(REFINEMENT / 'metadata/sing-tree.json', tree_path.read_bytes())
    def fetch(e):
        path = REFINEMENT / 'supplemental-source/sing' / e['path']
        url = 'https://raw.githubusercontent.com/SagerNet/sing/' + SING_COMMIT + '/' + e['path']
        cached = path.exists()
        if cached:
            data = path.read_bytes()
        else:
            request = urllib.request.Request(url, headers={'User-Agent':'Tideway-S0-A2-source'})
            with urllib.request.urlopen(request, timeout=20) as response:
                assert response.url == url
                data = response.read(512 * 1024 + 1)
        assert len(data) <= 512 * 1024 and blob_digest(data) == e['sha'], e['path']
        immutable_bytes(path, data)
        return {'path':e['path'],'url':url,'sha256':digest(data),'git_blob_sha1':e['sha'],
                'bytes':len(data),'status':'cached' if cached else 'downloaded','matches':True}
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        rows = list(pool.map(fetch, selected))
    receipt = {'as_of':now(),'commit':SING_COMMIT,'tree_sha256':digest(tree_path.read_bytes()),
               'selection':'31 production common/json .go files; excludes tests/docs/examples',
               'files':sorted(rows,key=lambda x:x['path']),'failures':[], 'key_operation':False}
    save(EVIDENCE/'supplemental-acquisition.json',receipt)
    print('31 fixed dependency source blobs verified')

if __name__ == '__main__':
    main()
