const resourceTypes = new Map([
    ['image', 'image'], ['script', 'script'], ['stylesheet', 'style-sheet'],
    ['font', 'font'], ['media', 'media'],
]);
const hostName = /^[a-z0-9-]+(?:\.[a-z0-9-]+)*$/i;
const exactURL = /^\|(https?:\/\/[a-z0-9.-]+(?::[0-9]+)?\/[a-z0-9._/-]+)\|$/i;
const urlPrefix = /^\|(https?:\/\/[a-z0-9.-]+(?::[0-9]+)?\/[a-z0-9._/-]+)$/i;
const domainPath = /^\|\|([a-z0-9.-]+)(\/[a-z0-9._/-]+)$/i;
const hostPrefix = '^https?://([^/:@?#]+[.])?';
const escapeDots = value => value.replaceAll('.', '[.]');
export const ruleLimit = 500;

function translate(rule) {
    const { action, condition, _error } = rule;
    if (_error || !condition || !['block', 'allow'].includes(action?.type)) {
        return { reason: _error ? 'compiler' : 'action' };
    }
    const { resourceTypes: types, urlFilter, requestDomains, initiatorDomains,
        isUrlFilterCaseSensitive } = condition;
    const supported = ['resourceTypes', 'urlFilter', 'requestDomains', 'initiatorDomains',
        'isUrlFilterCaseSensitive'];
    if (Object.keys(condition).some(key => condition[key] !== undefined && !supported.includes(key))) {
        return { reason: condition.domainType ? 'party' : 'context' };
    }
    if (!types?.length || types.some(type => !resourceTypes.has(type))) {
        return { reason: 'resource type' };
    }
    if (initiatorDomains?.length && (action.type === 'allow' ||
            initiatorDomains.length > 64 || initiatorDomains.some(host => !hostName.test(host)))) {
        return { reason: 'initiator domain' };
    }

    let patterns;
    const exact = exactURL.exec(urlFilter ?? '');
    const prefix = urlPrefix.exec(urlFilter ?? '');
    const path = domainPath.exec(urlFilter ?? '');
    if (requestDomains?.length && !urlFilter && requestDomains.every(host => hostName.test(host))) {
        patterns = requestDomains.map(host => hostPrefix + escapeDots(host) + '[:/]');
    } else if (exact && !requestDomains) {
        patterns = ['^' + escapeDots(exact[1]) + '$'];
    } else if (prefix && !requestDomains) {
        patterns = ['^' + escapeDots(prefix[1])];
    } else if (path && !requestDomains && hostName.test(path[1])) {
        // A slash in the source filter immediately follows the host.
        patterns = [hostPrefix + escapeDots(path[1]) + escapeDots(path[2])];
    } else {
        return { reason: 'URL pattern' };
    }

    return { rules: patterns.map(pattern => {
        const trigger = {
            'url-filter': pattern,
            'url-filter-is-case-sensitive': isUrlFilterCaseSensitive === true,
            'resource-type': types.map(type => resourceTypes.get(type)),
        };
        if (initiatorDomains?.length) {
            trigger['if-frame-url'] = initiatorDomains.map(host =>
                hostPrefix + escapeDots(host) + '(:[0-9]+)?/');
        }
        return { trigger, action: { type: action.type === 'allow' ? 'ignore-previous-rules' : 'block' } };
    }) };
}

export function projectNetworkRules(ruleset) {
    const rules = [];
    const unsupported = {};
    // WebKit exceptions only affect earlier actions in this same list.
    const ordered = [...ruleset].sort((a, b) => (a.priority ?? 1) - (b.priority ?? 1) ||
        Number(a.action?.type === 'allow') - Number(b.action?.type === 'allow'));
    for (const rule of ordered) {
        const translated = translate(rule);
        if (translated.reason) {
            unsupported[translated.reason] = (unsupported[translated.reason] ?? 0) + 1;
        } else if (rules.length + translated.rules.length > ruleLimit) {
            unsupported.limit = (unsupported.limit ?? 0) + 1;
        } else {
            rules.push(...translated.rules);
        }
    }
    // A missing exception could make a seemingly compatible block unsafe.
    return { rules: Object.keys(unsupported).length === 0 ? rules : [], unsupported };
}
