'use strict';

const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const path = require('node:path');
const [upstream, emitter, fixtureHome] = process.argv.slice(2);
const { panel, details, walk, FORMS } = require(path.resolve(upstream, 'dylib/tests/panel-behavior/harness.js'));
const [ready, feats] = execFileSync(emitter, ['read-plugin', fixtureHome], { encoding: 'utf8' }).trim().split('\n');
const tool = 'smm-proton-hadron';
const guarded = 'smm-proton-27.0.0.41303-fex';
const hud = 'Hadron Metal HUD';
const scale = 'Hadron MetalFX upscaling';
const expected = [hud, scale, 'Hadron vertical sync', 'Hadron precise scrolling'].sort();
for (const form of Object.keys(FORMS)) {
    const { render, written } = panel(emitter, form, undefined, {
        ready, feats, tools: ['notproton-26.3', 'notproton-fex', guarded], fexTools: ['notproton-fex', guarded],
    });
    const rows = (selected, options = '-novid') =>
        walk(render({ details: details(options, { strCompatToolName: selected }) })).filter(node => node.props?.label);
    const labels = nodes => nodes.map(node => node.props.label);
    for (const selected of ['notproton-26.3', 'notproton-fex', guarded]) {
        const names = labels(rows(selected));
        assert(names.includes('MSync') && names.includes('Graphics'), selected);
        assert(!names.some(name => expected.includes(name)));
    }
    const hadron = rows(tool);
    assert.deepEqual(labels(hadron).filter(name => name.startsWith('Hadron ')).sort(), expected);
    assert(!labels(hadron).includes('MSync'));
    hadron.find(n => n.props.label === hud).props.onChange(true);
    const enabled = written.at(-1).opts;
    assert.equal(enabled, 'env SMM_HADRON_HUD=1 %command% -novid');
    assert.equal(rows(tool, enabled).find(n => n.props.label === hud).props.checked, true);
    assert(!labels(rows('notproton-fex', enabled)).includes(hud));
    rows(tool, enabled).find(n => n.props.label === scale).props.onChange({ data: '2.0' });
    assert.match(written.at(-1).opts, /SMM_HADRON_SCALE=2\.0/);
    assert.match(written.at(-1).opts, /SMM_HADRON_HUD=1/);
    assert(written.at(-1).opts.endsWith(' -novid'));
    console.log('PASS released NotProton panel', form, '— CrossOver and Hadron rows, HUD toggle and scale');
}
