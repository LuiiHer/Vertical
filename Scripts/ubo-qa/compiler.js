import { projectNetworkRules } from '/projection.js';
import { dnrRulesetFromRawLists } from '/upstream/js/static-dnr-filtering.js';
import * as scriptlets from '/upstream/js/make-scriptlets.js';
import { builtinScriptlets } from '/upstream/js/resources/scriptlets.js';

async function read(path) {
    const response = await fetch(path);
    if (!response.ok) { throw new Error(path + ': HTTP ' + response.status); }
    return response.text();
}

export async function compileFixture(updated) {
    const text = (await read('/filters.txt')).replaceAll(
        /\|\|localhost(\/[a-z.-]+)(?=\$)/g, (_, path) => '|' + location.origin + path + (path === '/frame-block.png' ? '' : '|')
    );
    const result = await dnrRulesetFromRawLists([
        { name: 'Vertical loopback fixture', text: text + (updated ? '\n@@|' + location.origin + '/blocked.png|$image' : '') },
    ], { extensionPaths: [['noopjs', '/web_accessible_resources/noop.js']] });
    if (result.network.ruleset.some(rule => rule._error)) {
        throw new Error(JSON.stringify(result.network.ruleset.filter(rule => rule._error)));
    }
    scriptlets.resetAll();
    scriptlets.init(builtinScriptlets);
    for (const details of result.scriptlet.values()) {
        scriptlets.compile('fixture', details);
    }
    const [begin, core, end] = await Promise.all(
        ['scriptlet-begin', 'scriptlet', 'scriptlet-end'].map(name =>
            read('/upstream/js/' + name + '.template.js'))
    );
    const secret = 'vertical-loopback-fixture';
    const framework = scriptlets.commitFramework(begin, end, secret).MAIN;
    const script = scriptlets.commit('fixture', core, secret).MAIN;
    const cosmetics = [];
    for (const [selector, details] of result.specificCosmetic) {
        if (details.rejected || !details.matches?.includes('localhost') ||
                details.excludeMatches?.length || !/^[.#][A-Za-z][A-Za-z0-9_-]*$/.test(selector)) {
            throw new Error('Unsupported cosmetic fixture rule: ' + selector);
        }
        cosmetics.push({
            trigger: { 'url-filter': '^http://localhost:' },
            action: { type: 'css-display-none', selector },
        });
    }
    const projected = projectNetworkRules(result.network.ruleset.filter(rule => rule.action.type !== 'redirect'));
    if (Object.keys(projected.unsupported).length) {
        throw new Error(JSON.stringify(projected.unsupported));
    }
    const publisher = await read('/upstream/assets/ublock/filters.min.txt');
    const sample = ['||monad.network^$script,domain=shooshtime.com', '||images.outbrainimg.com^$image'];
    if (sample.some(line => !publisher.split(/\r?\n/).includes(line))) {
        throw new Error('The pinned publisher list no longer contains the named sample');
    }
    const { network } = await dnrRulesetFromRawLists([{ name: 'Pinned publisher sample', text: sample.join('\n') }]);
    if (projectNetworkRules(network.ruleset).rules.length !== 2) {
        throw new Error('Expected both publisher examples to project');
    }
    const unsupported = projectNetworkRules(result.network.ruleset);
    if (unsupported.rules.length || unsupported.unsupported.action !== 1) {
        throw new Error('Mixed supported and unsupported actions must be rejected together');
    }
    const typedBlock = { action: { type: 'block' }, condition: {
        requestDomains: ['localhost'], resourceTypes: ['image'],
    } };
    const partyRule = { ...typedBlock, condition: { ...typedBlock.condition, domainType: 'thirdParty' } };
    const withParty = projectNetworkRules([typedBlock, partyRule]);
    const tooMany = projectNetworkRules(Array.from({ length: 501 }, () => typedBlock));
    if (withParty.rules.length || withParty.unsupported.party !== 1 ||
            tooMany.rules.length || tooMany.unsupported.limit !== 1) {
        throw new Error('Unsupported party scopes and rule limits must reject the batch');
    }
    return {
        rules: result.network.ruleset,
        cosmetics: JSON.stringify(cosmetics),
        native: JSON.stringify(projected.rules),
        script: [framework.beginCode, script.code, framework.endCode].join('\n'),
    };
}
