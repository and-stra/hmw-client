"""Minimal C struct layout of OAT's T4 headers (all fields are 4-byte: int, float,
pointer, enum; arrays multiply; nested structs recurse)."""
import re

HEADER = r'F:\refs\source\OpenAssetTools\src\Common\Game\T4\T4_Assets.h'
_text = open(HEADER, encoding='utf-8', errors='replace').read()
_cache = {}


def body(name):
    m = re.search(r'\bstruct\s+' + re.escape(name) + r'\s*(?::[^{;]+)?\{', _text)
    if not m:
        raise KeyError(name)
    i = m.end()
    depth = 1
    while i < len(_text) and depth:
        if _text[i] == '{':
            depth += 1
        elif _text[i] == '}':
            depth -= 1
        i += 1
    return _text[m.end():i - 1]


def members(name):
    """[(field_name, element_count, type_name_or_None)] in declaration order."""
    out = []
    depth = 0
    current = ''
    text = body(name)
    for ch in text:
        if ch == '{':
            depth += 1
            current = ''
            continue
        if ch == '}':
            depth -= 1
            current = ''
            continue
        if depth:
            continue
        if ch == ';':
            decl = ' '.join(current.split())
            current = ''
            decl = re.sub(r'//.*', '', decl).strip()
            if not decl or decl.startswith('typedef') or decl.startswith('struct'):
                continue
            out.append(decl)
            continue
        current += ch
    fields = []
    for decl in out:
        m = re.match(r'^(.*?)\s*\**\s*([A-Za-z_]\w*)\s*(\[[^\]]*\])*\s*$', decl)
        if not m:
            continue
        base = m.group(1).strip()
        fname = m.group(2)
        dims = re.findall(r'\[([^\]]*)\]', decl)
        count = 1
        for d in dims:
            d = d.strip()
            count *= int(d) if d.isdigit() else 1
        is_pointer = '*' in decl
        if is_pointer:
            fields.append((fname, count, None))
            continue
        type_name = base.replace('struct ', '').strip()
        normalized = re.sub(r'\b(volatile|const|signed|struct|class)\b', '', type_name).strip()
        normalized = ' '.join(normalized.split())
        scalars = ('int', 'unsigned int', 'float', 'char', 'short', 'unsigned short', 'unsigned char',
                   'bool', 'uint32_t', 'int32_t', 'uint16_t', 'int16_t', 'uint8_t', 'int8_t',
                   'unsigned', 'unsigned __int64', 'int64_t', 'uint64_t', 'double', 'long')
        if normalized in scalars or not normalized:
            type_name = None
        else:
            type_name = normalized
        fields.append((fname, count, type_name))
    return fields


def layout(name):
    """[(field_name, offset, count, type_name_or_None, size)] and total size."""
    if name in _cache:
        return _cache[name]
    try:
        fields = members(name)
    except KeyError:
        _cache[name] = ([], 4)   # an enum or a type from another header: one 4-byte word
        return _cache[name]
    offset = 0
    out = []
    for fname, count, type_name in fields:
        if type_name:
            sub_size = layout(type_name)[1]
            size = sub_size * count
        else:
            size = 4 * count
        out.append((fname, offset, count, type_name, size))
        offset += size
    _cache[name] = (out, offset)
    return out, offset


if __name__ == '__main__':
    for asset in ('GfxWorld', 'clipMap_t', 'ComWorld', 'GameWorldMp', 'MapEnts', 'GfxImage', 'Material', 'XModel'):
        try:
            fields, size = layout(asset)
            print('%-12s size %4d  fields %3d' % (asset, size, len(fields)))
        except KeyError:
            print(asset, 'not found')

