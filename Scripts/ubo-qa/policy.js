import { dnrRulesetFromRawLists } from './static-dnr-filtering.js';
import { projectNetworkRules } from './vertical-projection.js';

let pending = Promise.resolve();

export function publishPolicy(core, saved) {
    pending = pending.catch(console.error).then(async () => {
        const enabled = core.selectedFilterLists.includes(core.userFiltersPath);
        const text = enabled ? saved ?? (await core.loadUserFilters()).content : '';
        const exclusions = core.trustedSites.toLines().filter(line => line && !line.startsWith('#'));
        const hosts = exclusions.filter(line => /^[a-z0-9][a-z0-9.-]*$/i.test(line));
        const invalidExclusions = exclusions.filter(line => line.includes('://') ? /^https?:\/\//i.test(line) :
            !hosts.includes(line) && !line.endsWith('-scheme')).length;
        const directives = text.split(/\r?\n/).filter(line => /^\s*!#/.test(line)).length;
        let projection = { rules: [], unsupported: {} };
        if (new TextEncoder().encode(text).length > 512_000) {
            projection.unsupported.limit = 1;
        } else {
            try {
                const { network } = await dnrRulesetFromRawLists([{ name: 'My filters', text }]);
                projection = projectNetworkRules(network.ruleset);
            } catch {
                projection.unsupported.compiler = 1;
            }
        }
        const { rules, unsupported } = projection;
        if (invalidExclusions) { unsupported['trusted site'] = invalidExclusions; }
        if (directives) { unsupported.directive = directives; }
        return browser.runtime.sendNativeMessage('vertical-ubo-policy', {
            rules: Object.keys(unsupported).length ? [] : rules, hosts, unsupported,
        });
    });
    return pending.catch(console.error);
}
