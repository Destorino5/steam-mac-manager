'use strict';

const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

// Feed the actual panel output to the shipped adapter the way Mac Steam appends
// ordinary options. No shell processes the text between these two components.
function launchHadron(options, hudState) {
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'smm-panel-'));
    try {
        const dir = path.join(work, 'staged', 'scripts');
        const result = path.join(work, 'result');
        fs.mkdirSync(dir, {recursive:true});
        const adapter = path.join(work, 'hadron-adapter');
        fs.copyFileSync('Resources/adapter/tool/run', adapter);
        fs.chmodSync(adapter, 0o755);
        fs.writeFileSync(path.join(dir, 'steam-run'), '#!/bin/sh\n' +
            'printf "%s\\n" "${MTL_HUD_ENABLED:-off}" "$@" > "$SMM_RESULT"\n', {mode:0o755});
        const args = options ? options.split(' ') : [];
        assert(!args.includes('env') && !args.includes('%command%'));
        const env = {...process.env, SMM_RESULT:result, SMM_SELECTED_HADRON:path.dirname(dir),
            STEAM_COMPAT_DATA_PATH:path.join(work,'steamapps','compatdata','2420510')};
        delete env.MTL_HUD_ENABLED;
        delete env.SMM_HADRON_HUD;
        execFileSync(adapter, ['waitforexitandrun', 'HoloCure.exe', ...args], {env});
        assert.deepEqual(fs.readFileSync(result,'utf8').trimEnd().split('\n'), [hudState, 'waitforexitandrun', 'HoloCure.exe', '-novid']);
    } finally { fs.rmSync(work,{recursive:true,force:true}); }
}

const [upstream, emitter, fixtureHome] = process.argv.slice(2);
const { panel, details, walk, FORMS } = require(path.resolve(upstream, 'dylib/tests/panel-behavior/harness.js'));
const [ready, feats] = execFileSync(emitter, ['read-plugin', fixtureHome], { encoding: 'utf8' }).trim().split('\n');
const tool = 'smm-proton-hadron-latest';
const guarded = 'smm-proton-27.0.0.41303-fex';
const fex = ['notproton-fex', guarded, 'smm-proton-cx-fex-preview-latest', 'smm-proton-cx-fex-preview-27.0.0.41303-fex',
    'smm-proton-cx-fex-stable-latest'];
const rosetta = ['notproton-26.3', 'smm-proton-cx-rosetta-preview-27.0.0.41303-fex',
    'smm-proton-cx-rosetta-preview-latest', 'smm-proton-cx-rosetta-stable-latest', 'smm-proton-cx-rosetta-stable-26.3.0.39832'];
const hadronIDs = [tool, 'smm-proton-hadron-0.4.0-db928256', 'smm-proton-hadron-0.4.1-b987338b', 'smm-proton-hadron-latest'];
const bridgeplay = ['smm-proton-bridgeplay-11.15', 'smm-proton-bridgeplay-11.17', 'smm-proton-bridgeplay-latest'];
const hud = 'Hadron Metal HUD';
const scale = 'Hadron MetalFX upscaling';
const expected = [hud, scale, 'Hadron vertical sync', 'Hadron precise scrolling'].sort();
for (const form of Object.keys(FORMS)) {
    const preview = 'smm-proton-cx-fex-preview-latest';
    const { render, written } = panel(emitter, form, {
        document: { documentElement: { lang: 'en' } },
        MSCXBuilds: [{id:preview, build:'27.0.0.41428-fex', runner:'fex', dm:1, xa:1}],
    }, {
        ready, feats, fallback: tool, tools: [...rosetta, ...fex], fexTools: fex,
    });
    const rows = (selected, options = '-novid') =>
        walk(render({ details: details(options, { strCompatToolName: selected }) })).filter(node => node.props?.label);
    const labels = nodes => nodes.map(node => node.props.label);
    for (const selected of [...rosetta, ...fex]) {
        const names = labels(rows(selected));
        assert(names.includes('MSync') && names.includes('Graphics'), selected);
        assert(!names.some(name => expected.includes(name)));
        assert.equal(names.includes('CPU Emulation'), fex.includes(selected), selected);
        assert.equal(names.includes('Advertise AVX2 to Rosetta'), rosetta.includes(selected), selected);
    }
    const emulation = rows(preview).find(n => n.props.label === 'Emulation');
    assert.deepEqual(emulation.props.rgOptions.map(o => o.data), ['', 'fex', 'crossarch']);
    emulation.props.onChange({data:'crossarch'});
    assert(written.at(-1).opts.includes('CX_X86_EMULATOR=crossarch'));
    const hasMetal = id => walk(render({details:details("", {strCompatToolName:id})})).some(n => n.props?.rgOptions?.some(o => o.data === 'd3dmetal'));
    assert(hasMetal(preview) && !hasMetal(guarded));
    assert(!labels(rows(guarded)).includes('Emulation'));
    assert(!labels(rows('smm-proton-cx-rosetta-preview-latest')).includes('Emulation'));
    for (const selected of hadronIDs) {
        const names = labels(rows(selected));
        assert.deepEqual(names.filter(name => name.startsWith('Hadron ')).sort(), expected);
        assert(!names.includes('MSync'), selected);
        assert(!names.some(name => name.includes('Scoped ')), selected);
    }
    assert(labels(rows('smm-proton-cx-fex-preview-latest')).includes('Scoped FEX plugin'));
    assert(!labels(rows('smm-proton-cx-fex-preview-latest')).includes('Scoped Rosetta plugin'));
    assert(labels(rows('smm-proton-cx-rosetta-preview-latest')).includes('Scoped Rosetta plugin'));
    assert(!labels(rows('smm-proton-cx-rosetta-preview-latest')).includes('Scoped FEX plugin'));
    for (const id of bridgeplay) {
        const selected = rows(id, '-novid');
        const fields = labels(selected);
        assert.deepEqual(fields.filter(n => n.startsWith('Bridgeplay ')).sort(),
            ['Bridgeplay Metal HUD', 'Bridgeplay Retina mode', 'Bridgeplay graphics backend'].sort());
        assert(!fields.includes(hud) && !fields.includes('MSync'));
        selected.find(n => n.props.label === 'Bridgeplay graphics backend').props.onChange({ data: 'dxvk' });
        const options = written.at(-1).opts;
        assert.equal(options, 'SMM_BRIDGEPLAY_BACKEND=dxvk -novid');
        rows(id, options).find(n => n.props.label === 'Bridgeplay Metal HUD').props.onChange(true);
        const enabled = written.at(-1).opts;
        assert(enabled.includes('SMM_BRIDGEPLAY_HUD=1'));
        rows(id, enabled).find(n => n.props.label === 'Bridgeplay Metal HUD').props.onChange(false);
        assert.equal(written.at(-1).opts, options);
        for (const other of [tool, ...rosetta, ...fex]) assert(!labels(rows(other)).includes('Bridgeplay Metal HUD'));
    }
    for (const id of ['smm-proton-protium-latest', 'smm-proton-protium-0.6.2', 'smm-proton-protium-0.7.0']) {
        const options = '--title "two words"';
        const selected = rows(id, options);
        assert.equal(labels(selected).filter(n => n.startsWith('Protium ')).length, 8);
        assert(!labels(selected).some(n => n === 'MSync' || /^(Bridgeplay|Hadron) /.test(n)));
        selected.find(n => n.props.label === 'Protium Metal HUD').props.onChange(true);
        assert.equal(written.at(-1).opts, 'SMM_PROTIUM_HUD=1 ' + options);
        rows(id, written.at(-1).opts).find(n => n.props.label === 'Protium Metal HUD').props.onChange(false);
        assert.equal(written.at(-1).opts, options);
        rows(id, written.at(-1).opts).find(n => n.props.label === 'Protium Steam overlay').props.onChange({ data: 'all' });
        assert.equal(written.at(-1).opts, 'SMM_PROTIUM_OVERLAY=all ' + options);
        for (const other of [...bridgeplay, ...hadronIDs, ...fex, ...rosetta]) {
            assert(!labels(rows(other)).some(n => n.startsWith('Protium ')));
        }
    }
    const hadron = rows(hadronIDs[1]);
    assert.deepEqual(labels(hadron).filter(name => name.startsWith('Hadron ')).sort(), expected);
    assert(!labels(hadron).includes('MSync'));
    hadron.find(n => n.props.label === hud).props.onChange(true);
    const enabled = written.at(-1).opts;
    assert.equal(enabled, 'SMM_HADRON_HUD=1 -novid');
    launchHadron(enabled, '1');
    rows(tool, enabled).find(n => n.props.label === hud).props.onChange(false);
    launchHadron(written.at(-1).opts, 'off');
    for (const [initial, after] of [
        [enabled, '-novid'], ['env SMM_HADRON_HUD=1 %command%', ''],
        ['env %command%', ''], ['SMM_HADRON_HUD=1 --title "keep two words"', '--title "keep two words"'],
        ['--note "SMM_HADRON_HUD=1" -novid', '--note "SMM_HADRON_HUD=1" -novid']
    ]) {
        rows(tool, initial).find(n => n.props.label === hud).props.onChange(false);
        assert.equal(written.at(-1).opts, after);
    }
    for (const selected of hadronIDs) {
        rows(selected, '').find(n => n.props.label === hud).props.onChange(true);
        assert.equal(written.at(-1).opts, 'SMM_HADRON_HUD=1');
        rows(selected, written.at(-1).opts).find(n => n.props.label === hud).props.onChange(false);
        assert.equal(written.at(-1).opts, '');
    }
    assert.equal(rows(tool, enabled).find(n => n.props.label === hud).props.checked, true);
    assert(!labels(rows('notproton-fex', enabled)).includes(hud));
    rows(tool, enabled).find(n => n.props.label === scale).props.onChange({ data: '2.0' });
    assert.match(written.at(-1).opts, /SMM_HADRON_SCALE=2\.0/);
    assert.match(written.at(-1).opts, /SMM_HADRON_HUD=1/);
    assert(written.at(-1).opts.endsWith(' -novid'));
    console.log('PASS SMM Steam panel', form, '— CrossOver and Hadron rows, HUD toggle and scale');
}
