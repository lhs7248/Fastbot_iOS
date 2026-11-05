"""Bounded literal observation schema. This never changes allowed_labels."""
import json


def validate_business_profile(profile):
    def text(value):
        return isinstance(value, str) and value and value == value.strip() and len(value.encode('utf-16-le', errors='surrogatepass')) <= 200 and not any(ord(c) < 32 or ord(c) == 127 or 0xD800 <= ord(c) <= 0xDFFF for c in value)
    def keys(value, allowed):
        return isinstance(value, dict) and not set(value) - set(allowed)
    def labels(value):
        return isinstance(value, list) and 1 <= len(value) <= 8 and all(text(s) for s in value) and len(set(value)) == len(value)
    if not keys(profile, ('version', 'pages', 'min_business_pages', 'min_distinct_details', 'require_catalogue')):
        raise ValueError('invalid business_profile keys')
    for key, low, high in [('version', 1, 1), ('min_business_pages', 1, 16), ('min_distinct_details', 1, 100)]:
        if type(profile.get(key)) is not int or not low <= profile[key] <= high:
            raise ValueError('invalid business_profile '+key)
    pages = profile.get('pages')
    if type(profile.get('require_catalogue')) is not bool or not isinstance(pages, list) or not 1 <= len(pages) <= 16:
        raise ValueError('invalid business_profile pages/require_catalogue')
    ids, headers, kinds = set(), set(), set()
    for page in pages:
        if not keys(page, ('id', 'kind', 'scope_identifier', 'header', 'required_labels', 'entry_labels', 'record')):
            raise ValueError('invalid business page keys')
        if any(not text(page.get(k)) for k in ('id', 'scope_identifier', 'header')) or page.get('kind') not in ('business', 'catalogue', 'detail') or not labels(page.get('required_labels')):
            raise ValueError('invalid business page identity')
        if page['id'] in ids or page['header'] in headers:
            raise ValueError('ambiguous business page identity')
        ids.add(page['id']); headers.add(page['header']); kinds.add(page['kind'])
        if 'entry_labels' in page and not labels(page['entry_labels']):
            raise ValueError('invalid business entry_labels')
        if page['kind'] == 'catalogue' and not labels(page.get('entry_labels')):
            raise ValueError('catalogue requires literal entry_labels')
        if page['kind'] == 'detail':
            record = page.get('record')
            if not keys(record, ('label_prefix', 'identifier')) or not text(record.get('label_prefix')) or ('identifier' in record and not text(record['identifier'])):
                raise ValueError('invalid detail record rule')
        elif 'record' in page:
            raise ValueError('record rule requires detail page')
    if 'detail' not in kinds or (profile['require_catalogue'] and 'catalogue' not in kinds) or profile['min_business_pages'] > sum(page['kind']=='business' for page in pages):
        raise ValueError('business profile cannot meet configured thresholds')
    if len(json.dumps(profile, ensure_ascii=False).encode('utf-8')) > 32768:
        raise ValueError('business_profile exceeds 32768 bytes')
    return profile
