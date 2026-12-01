"""Pre-execution gate for owned, non-secret G03 inputs, including malformed JSON.

This is a byte lexer for safety review, not an App JSONC parser or oracle. It
extracts decoded string keys without collapsing duplicates and never follows
references. The fixed fixture allowlist is narrower than the product schema.
"""
import json
from pathlib import Path
from common import ROOT, BUILD, digest

GATE_VERSION='s0-a2-gate-3'

ALLOWED_KEYS = set('log level output timestamp disabled ntp enabled interval write_to_system server server_port dns servers cache_capacity independent_cache disable_cache timeout strategy optimistic route final rules domain action outbounds inbounds type tag detour http_clients version headers tls certificate certificate_path certificate_public_key_sha256 client_auth certificate_providers email http_client max_concurrent_streams initial_packet_size'.split()) | {'$schema'}
FORBIDDEN_KEYS = {'key','key_path','private_key','private_key_path','pre_shared_key','secret','token','password','ssh','ech','reality','acme','credentials','api_key','account_key'}

def strings(raw):
    """Yield string token bytes and the byte immediately after the token."""
    i = 0
    while i < len(raw):
        if raw[i:i+2] == b'//' or raw[i:i+1] == b'#':
            end = raw.find(b'\n', i)
            i = len(raw) if end < 0 else end + 1
        elif raw[i:i+2] == b'/*':
            end = raw.find(b'*/', i + 2)
            i = len(raw) if end < 0 else end + 2
        elif raw[i] == 34:
            start = i
            i += 1
            while i < len(raw):
                if raw[i] == 92:
                    i += 2
                elif raw[i] == 34:
                    i += 1
                    yield raw[start:i], i
                    break
                else:
                    i += 1
        else:
            i += 1

def skip_layout(raw, i):
    while i < len(raw):
        if raw[i] in b' \t\r\n':
            i += 1
        elif raw[i:i+2] == b'//' or raw[i:i+1] == b'#':
            end = raw.find(b'\n', i)
            i = len(raw) if end < 0 else end + 1
        elif raw[i:i+2] == b'/*':
            end = raw.find(b'*/', i+2)
            i = len(raw) if end < 0 else end + 2
        else:
            return i
    return i

def path_values(raw):
    """Decode every immediate string reference; never look at later members."""
    i=skip_layout(raw,0)
    array=i<len(raw) and raw[i:i+1]==b'['
    if array: i=skip_layout(raw,i+1)
    values=[]
    while i<len(raw):
        if array and raw[i:i+1]==b']': return values
        if raw[i:i+1]!=b'"': raise ValueError('reference must be string or array of strings')
        token,end=next(strings(raw[i:]))
        value=json.loads(token.decode('utf-8'))
        if not isinstance(value,str): raise ValueError('non-string reference')
        values.append(value);i=skip_layout(raw,i+end)
        if not array: return values
        if raw[i:i+1]==b']': return values
        if raw[i:i+1]!=b',': raise ValueError('malformed reference array')
        i=skip_layout(raw,i+1)
        if len(values)>64: raise ValueError('reference array exceeds fixture gate budget')
    raise ValueError('unterminated reference value')

def link_free_owned(path, allow_directory=False):
    """Inspect lexical components, never resolve/follow a link before checking."""
    if not path.is_absolute() or '..' in path.parts:
        return False
    try:
        pieces=path.relative_to(ROOT).parts
    except ValueError:
        return False
    current=ROOT
    if current.is_symlink(): return False
    for part in pieces:
        current=current/part
        if current.is_symlink(): return False
        if not current.exists(): return False
    return path.is_dir() if allow_directory else path.is_file()

def approve_reference(cwd,value,assets):
    relative=Path(value)
    if relative.is_absolute() or '..' in relative.parts:
        raise ValueError('absolute or escaping reference forbidden')
    lexical=cwd/relative
    if lexical not in assets:
        raise ValueError('unapproved asset reference')
    if not link_free_owned(lexical):
        raise ValueError('symlink, missing or non-file asset reference')
    return lexical

def audit(raw, cwd, assets):
    errors = []
    keys = []
    values = []
    references = []
    if BUILD not in cwd.parents or not link_free_owned(cwd,True):
        errors.append('cwd is not existing isolated owned directory')
    for token, end in strings(raw):
        try:
            value = json.loads(token.decode('utf-8'))
        except (UnicodeDecodeError, ValueError):
            # Malformed value strings remain parser probes, never references.
            # An undecodable key is rejected before execution.
            value = None
        tail = raw[skip_layout(raw, end):]
        if tail.startswith(b':'):
            if value is None:
                errors.append('undecodable string key')
                continue
            folded = value.casefold()
            keys.append(value)
            if folded in FORBIDDEN_KEYS or folded.endswith(('key_path','private_key','password','secret','token')):
                errors.append('protected credential/key field: ' + value)
            elif folded not in ALLOWED_KEYS:
                # Arbitrary header/map keys are permitted only for the curated
                # non-reference Unicode cases below, never path-like fields.
                if value not in {'é','e\u0301','name','Name','x-test','x-other','mystery','値','😀'}:
                    errors.append('key outside fixed fixture allowlist: ' + value)
            if folded.endswith('_path'):
                try:
                    for value in path_values(tail[1:]):
                        references.append(approve_reference(cwd,value,assets))
                except (ValueError, TypeError, UnicodeDecodeError, StopIteration) as error:
                    errors.append('invalid reference value: '+str(error))
        elif value is not None:
            values.append(value)
    if any(x == 'ssh' for x in values):
        errors.append('SSH branch forbidden')
    checked=[]
    if not errors:
        # Validate all keys and all lexical targets before the first asset read.
        for reference in references:
            if digest(reference.read_bytes())!=assets[reference]:
                errors.append('asset hash drift')
            checked.append(str(reference))
    return {'status':'passed' if not errors else 'rejected','raw_sha256':digest(raw),'gate_version':GATE_VERSION,
            'decoded_keys':keys,'errors':errors,'cwd':str(cwd),
            'approved_non_secret_assets':{str(p):sha for p,sha in assets.items()},
            'asset_bytes_read':checked,
            'no_private_key_fields':not any('protected credential' in x for x in errors),
            'network_or_constructor_execution':False}

def audit_command(argv, cwd, output=None):
    if argv[1] not in {'format','merge'} or '--write' in argv or '-w' in argv:
        raise ValueError('only format without write or safe merge permitted')
    if '-C' in argv or '--config-directory' in argv or '-c' not in argv or '-D' not in argv:
        raise ValueError('explicit config and isolated working directory required')
    if Path(argv[argv.index('-D')+1]) != cwd or not link_free_owned(cwd,True):
        raise ValueError('working directory mismatch')
    if output is not None:
        if argv[1] != 'merge' or output.exists() or output.is_symlink() or output.parent != cwd:
            raise ValueError('merge output must be absent owned case file')
    return True
