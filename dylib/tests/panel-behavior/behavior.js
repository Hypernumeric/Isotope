// What the panel renders, checked against both forms of the one payload.
'use strict';
const { panel, walk, details, runner, FORMS } = require('./harness');

const emit = process.argv[2];
if (!emit) { console.error('usage: behavior.js <emit>'); process.exit(2); }

let failed = 0;
for (const form of Object.keys(FORMS)) {
  const { render: P, written } = panel(emit, form);
  const t = runner(form);
  const nodes = opts => walk(P({ details: details(opts + ' %command%') }));
  const toggles = ns => ns.filter(x => x.type === 'Toggle').map(x => x.props.label);
  const sections = ns => ns.filter(x => x.type === 'Section').map(x => x.props.label.split(' ')[0]);
  const last = () => (written.length ? written[written.length - 1].opts : '');

  t.ok(P({ details: details('', { vecPlatforms: ['osx'], strCompatToolName: '' }) }) === null,
       'a mac build with nothing pinned renders no panel');
  t.ok(P({ details: details('', { unAppID: 3420702832, vecPlatforms: ['osx'],
                                  strCompatToolName: '' }) }) !== null,
       'a shortcut renders the panel before a tool name reaches the page');

  let r = nodes('');
  t.ok(toggles(r).length === 7 && sections(r).length === 3, 'automatic shows seven toggles in three sections');
  t.ok(r.filter(x => x.type === 'Dropdown').length === 2, 'two dropdowns');
  t.ok(!('label' in r.find(x => x.type === 'Dropdown').props), 'the backend dropdown carries no label column');

  r = nodes('CX_GRAPHICS_BACKEND=dxmt');
  t.ok(toggles(r).filter(l => l === 'DLSS').length === 1 && sections(r).includes('MetalFX'),
       'dxmt keeps one DLSS and keeps MetalFX');
  r = nodes('CX_GRAPHICS_BACKEND=d3dmetal');
  t.ok(toggles(r).filter(l => l === 'DLSS').length === 1 && !sections(r).includes('MetalFX'),
       'd3dmetal keeps one DLSS and hides MetalFX');
  // Both flags are labeled DLSS, so a backend showing its own and its neighbor's
  // would put the same word on two rows.
  for (const b of ['', 'd3dmetal', 'dxmt', 'dxvk', 'wined3d']) {
    const ls = toggles(nodes(b ? 'CX_GRAPHICS_BACKEND=' + b : ''));
    t.ok(ls.filter(l => l === 'DLSS').length === (b === 'dxvk' || b === 'wined3d' ? 0 : 1),
         `${b || 'automatic'} shows DLSS at most once (${ls.join(',')})`);
  }
  // The row that writes the flag the chosen backend actually reads.
  const dlss = (b, key) => {
    written.length = 0;
    nodes('CX_GRAPHICS_BACKEND=' + b).find(x => x.props.label === 'DLSS').props.onChange(true);
    t.ok(last().includes(key + '=1'), `${b} DLSS writes ${key} (${last()})`);
  };
  dlss('d3dmetal', 'D3DM_ENABLE_METALFX');
  dlss('dxmt', 'DXMT_ENABLE_NVEXT');
  t.ok(nodes('CX_GRAPHICS_BACKEND=dxmt DXMT_ENABLE_NVEXT=1')
         .find(x => x.props.label === 'DLSS').props.checked === true,
       'the dxmt DLSS toggle reads as on from its argument');

  t.ok(nodes('CX_GRAPHICS_BACKEND=dxmt').find(x => x.type === 'Dropdown').props.selectedOption === 'dxmt',
       'the backend dropdown reflects the current value');
  t.ok(nodes('MTL_HUD_ENABLED=1').find(x => x.props.label === 'Metal HUD').props.checked === true,
       'a toggle reads as on from its argument');

  nodes('CX_GRAPHICS_BACKEND=dxmt').filter(x => x.type === 'Dropdown')[1].props.onChange({ data: '2.0' });
  t.ok(last().includes('metalSpatialUpscaleFactor=2.0'), 'the upscaler writes its factor');

  // The section names the factor, so a label promising a resolution to go and set in
  // the game is the wording this replaced.
  const upscaler = nodes('CX_GRAPHICS_BACKEND=dxmt').find(x => x.type === 'Section' &&
    x.props.label.indexOf('MetalFX') === 0);
  t.ok(/Samples from the resolution the game is set to/.test(upscaler.props.label),
       'the upscaler section says where it samples from');
  const factors = nodes('CX_GRAPHICS_BACKEND=dxmt').filter(x => x.type === 'Dropdown')[1]
    .props.rgOptions.map(o => o.label);
  t.ok(factors.join(',') === 'Off,1.5x,1.72x,2x,3x', `the factors name themselves (${factors.join(',')})`);

  // The value is the name wine gives the library, which is lower case, and the label is
  // the name in a list of four the reader picks from.
  const backends = nodes('').find(x => x.type === 'Dropdown').props.rgOptions;
  t.ok(backends.map(o => o.label).join(',') === 'Automatic,D3DMetal,DXMT,DXVK,WineD3D',
       `the backends name themselves (${backends.map(o => o.label).join(',')})`);
  t.ok(backends.map(o => o.data).join(',') === ',d3dmetal,dxmt,dxvk,wined3d',
       'the backend values stay as the tool reads them');

  const root = P({ details: details('') });
  t.ok(root.props.className === 'MSCXPanel', 'the panel root carries its own class');
  const classes = nodes('').filter(x => x.type === 'Toggle').map(x => x.props.className);
  t.ok(classes.length === 7 && classes.every(c => c === 'MSCXRow'), 'every checkbox carries the row class');
  const raw = o => nodes(o).find(x => x.props.label === 'Let games read controllers directly (May break Steam Input. Not recommended)');
  t.ok(sections(nodes('')).includes('Controllers') && raw('').props.checked === false,
       'controller hiding is on unless the game says otherwise');
  written.length = 0;
  nodes('').find(x => x.props.label === 'Disable hidraw').props.onChange(true);
  t.ok(last().trim() === 'NOTPROTON_DISABLE_HIDRAW=1 %command%', `hidraw (${last()})`);
  written.length = 0;
  raw('').props.onChange(true);
  t.ok(last().trim() === 'NOTPROTON_RAW_CONTROLLERS=1 %command%', `the controller row writes its flag (${last()})`);
  t.ok(raw('NOTPROTON_RAW_CONTROLLERS=1').props.checked === true, 'the controller row reads its flag');
  written.length = 0;
  raw('NOTPROTON_RAW_CONTROLLERS=1 WINEMSYNC=1').props.onChange(false);
  t.ok(last().trim() === 'WINEMSYNC=1 %command%', `turning the controller row off removes its flag (${last()})`);
  const css = nodes('').filter(x => x.type === 'style');
  t.ok(css.length === 1 && css[0].props.children.includes('.MSCXPanel .MSCXRow{'),
       'the panel carries one stylesheet defining the row rule');
  t.ok(css[0].props.children.includes('.MSCXPanel .MSCXRowDesc>:last-child{flex-basis:100%}'),
       'and the rule that drops a description onto its own line');

  const FEATS = JSON.stringify([
    { k: 'NOTPROTON_ALPHA', l: 'Alpha', on: '1', off: '', dep: '', d: '' },
    { k: 'NOTPROTON_BETA', l: 'Beta', on: '1', off: '0', dep: '', d: 'Why Beta.' },
    { k: 'NOTPROTON_BETA_SUB', l: 'Beta: extra', on: '1', off: '0',
      dep: 'NOTPROTON_BETA', d: '' },
  ]).replace(/"(\w+)":/g, '$1:');

  t.ok(!sections(nodes('')).includes('Developer'),
       'no plugins means no Developer section');
  // rows.length && <jsx> puts a stray "0" on the page when there are no rows.
  const hasZero = n => {
    if (n === 0) return true;
    if (!n || typeof n !== 'object') return false;
    if (Array.isArray(n)) return n.some(hasZero);
    if (typeof n.type === 'function') return hasZero(n.type(n.props));
    return !!(n.props && n.props.children) && hasZero(n.props.children);
  };
  t.ok(hasZero({ props: { children: [1 && 'x', 0 && 'y'] } }),
       'the stray-zero scanner finds a zero when there is one');
  t.ok(!hasZero(P({ details: details('') })),
       'no plugins renders nothing rather than a literal 0');

  const { render: PF } = panel(emit, form, undefined,
                              { ready: '{"NOTPROTON_ALPHA":0}', feats: FEATS });
  const fnodes = opts => walk(PF({ details: details(opts) }));
  const frows = opts => fnodes(opts).filter(x => x.type === 'Toggle');
  const flabels = opts => frows(opts).map(x => x.props.label);
  const alpha = o => frows(o).find(x => x.props.label.startsWith('Alpha'));

  t.ok(fnodes('').filter(x => x.type === 'Section')
         .some(x => x.props.label === 'Developer'),
       'plugins add a Developer section');
  t.ok(!flabels('').some(l => l.startsWith('Beta:')),
       'a dependent row stays hidden while its parent is off');
  t.ok(flabels('NOTPROTON_BETA=1 %command%').some(l => l.startsWith('Beta:')),
       'a dependent row appears once its parent is on');
  t.ok(!flabels('NOTPROTON_BETA=0 %command%').some(l => l.startsWith('Beta:')),
       'a parent at its off value does not count as on');
  t.ok(alpha('') && alpha('').props.disabled === true,
       'a plugin whose assets are missing renders disabled');
  t.ok(alpha('').props.label.endsWith('(not installed)'),
       'it says why it cannot be used');
  t.ok(alpha('NOTPROTON_ALPHA=1 %command%').props.checked === false,
       'a stale launch option does not show it as on');
  t.ok(frows('').filter(x => x.props.disabled === true).length === 1,
       'only that one is disabled');
  t.ok(frows('').find(x => x.props.label === 'Beta').props.disabled === false,
       'a plugin with no readiness entry stays enabled');
  t.ok(frows('').find(x => x.props.label === 'Beta').props.className === 'MSCXRow MSCXRowDesc',
       'a row with a description opts out of the row-direction rule');
  t.ok(frows('').find(x => x.props.label.startsWith('Alpha')).props.className === 'MSCXRow',
       'a row without one keeps the plain row class');
  t.ok(frows('').find(x => x.props.label === 'Beta').props.description === 'Why Beta.',
       "a plugin's description reaches the row");
  t.ok(frows('').find(x => x.props.label.startsWith('Alpha')).props.description === undefined,
       'a plugin without one passes no description at all');

  const CHAIN = JSON.stringify([
    { k: 'NOTPROTON_BETA', l: 'Beta', on: '1', off: '0', dep: '', d: '' },
    { k: 'NOTPROTON_BETA_SUB', l: 'Beta: extra', on: '1', off: '0',
      dep: 'NOTPROTON_BETA', d: '' },
    { k: 'NOTPROTON_BETA_SUB_SUB', l: 'Beta: more', on: '1', off: '0',
      dep: 'NOTPROTON_BETA_SUB', d: '' },
  ]).replace(/"(\w+)":/g, '$1:');
  const chain = ready => {
    const { render } = panel(emit, form, undefined, { ready, feats: CHAIN });
    return o => walk(render({ details: details(o) }))
      .filter(x => x.type === 'Toggle').map(x => x.props.label);
  };
  t.ok(chain('{}')('NOTPROTON_BETA_SUB=1 NOTPROTON_BETA_SUB_SUB=1 %command%')
         .every(l => !l.startsWith('Beta:')),
       'a row stays hidden while any plugin above it is off');
  t.ok(chain('{}')('NOTPROTON_BETA=1 NOTPROTON_BETA_SUB=1 %command%').includes('Beta: more'),
       'and appears once the whole chain is on');
  t.ok(!chain('{"NOTPROTON_BETA":0}')('NOTPROTON_BETA=1 %command%').includes('Beta: extra'),
       'a parent that is not installed does not count as on');
  const { render: PB } = panel(emit, form, undefined,
                              { ready: '{"NOTPROTON_RAW_CONTROLLERS":0}', feats: CHAIN });
  t.ok(walk(PB({ details: details('') })).filter(x => x.type === 'Toggle')
         .every(x => x.props.disabled !== true),
       'readiness never disables a built-in row');

  const rowless = nodes('').filter(x => x.type === 'div' && typeof x.props.ref === 'function');
  t.ok(rowless.length === 0, 'no prefix row before the page defines one');
  const rowsFor = [];
  global.MSCXPrefixRow = (e, id) => rowsFor.push(id);
  const prefix = nodes('').filter(x => x.type === 'div' && typeof x.props.ref === 'function');
  if (prefix.length === 1) prefix[0].props.ref({});
  delete global.MSCXPrefixRow;
  t.ok(prefix.length === 1 && rowsFor[0] === 287700, 'the panel hosts the prefix row for its game');

  const { render: S } = panel(emit, form, undefined, { names: ['o', 't'] });
  const shadowed = walk(S({ details: details('CX_GRAPHICS_BACKEND=dxmt %command%') }));
  t.ok(JSON.stringify(shadowed) === JSON.stringify(nodes('CX_GRAPHICS_BACKEND=dxmt')),
       'a page naming its runtime and barrel o and t renders the same panel');

  const GB = JSON.stringify([
    { k: 'NOTPROTON_GBM', l: 'GbMatch', on: '1', off: '', dep: '', d: '', gb: 'dxmt' },
    { k: 'NOTPROTON_GBX', l: 'GbExcl', on: '1', off: '', dep: '', d: '', gb: 'dxvk' },
    { k: 'NOTPROTON_GBF', l: 'GbFree', on: '1', off: '', dep: '', d: '' },
    { k: 'NOTPROTON_GBA', l: 'GbAuto', on: '1', off: '', dep: '', d: '', gb: 'auto' },
    { k: 'NOTPROTON_GBD', l: 'GbDep', on: '1', off: '', dep: 'NOTPROTON_GBM', d: '' },
    { k: 'NOTPROTON_GBX2', l: 'GbDepX', on: '1', off: '', dep: 'NOTPROTON_GBX', d: '' },
    { k: 'NOTPROTON_GBG', l: 'GbGrand', on: '1', off: '', dep: 'NOTPROTON_GBD', d: '' },
  ]).replace(/"(\w+)":/g, '$1:');
  const { render: GF } = panel(emit, form, undefined,
                               { ready: '{}', feats: GB });
  const gnodes = opts => walk(GF({ details: details(opts + ' %command%') }));
  const glabels = opts => gnodes(opts).filter(x => x.type === 'Toggle')
    .map(x => x.props.label);
  t.ok(glabels('CX_GRAPHICS_BACKEND=dxmt').includes('GbMatch'),
       'a matching backend shows its row');
  t.ok(!glabels('CX_GRAPHICS_BACKEND=dxmt').includes('GbExcl'),
       'an excluded backend hides its row');
  t.ok(glabels('CX_GRAPHICS_BACKEND=dxmt').includes('GbFree'),
       'a row without a backend list shows everywhere');
  t.ok(glabels('').includes('GbAuto') && glabels('').includes('GbFree'),
       'automatic selection shows auto and unrestricted rows');
  t.ok(!glabels('').includes('GbMatch'),
       'automatic selection hides a dxmt-only row');
  t.ok(glabels('NOTPROTON_DXMT=1 CX_GRAPHICS_BACKEND=dxvk').includes('GbMatch'),
       'an explicit per-game DXMT flag overrides the backend for plugin visibility');
  t.ok(glabels('NOTPROTON_DXMT=1 NOTPROTON_DXVK=1').includes('GbExcl') &&
       !glabels('NOTPROTON_DXMT=1 NOTPROTON_DXVK=1').includes('GbMatch'),
       'DXVK wins when both per-game flags are set, as in the launcher');
  t.ok(glabels('NOTPROTON_DXVK=bad NOTPROTON_DXMT=1').includes('GbAuto'),
       'an invalid DXVK flag does not select DXMT implicitly');
  const globals = { document: { documentElement: { lang: 'en' } },
                    MSCXDefaultsData: { rosetta: { CX_GRAPHICS_BACKEND: 'dxmt', NOTPROTON_DXVK: '1' } } };
  const { render: inherited } = panel(emit, form, globals, { ready: '{}', feats: GB });
  const rows = toggles(walk(inherited({ details: details('') })));
  t.ok(rows.includes('GbMatch') && !rows.includes('GbExcl'),
       'only the supported backend setting can be inherited from runner defaults');
  const savedChain = ' NOTPROTON_GBM=1 NOTPROTON_GBD=1 NOTPROTON_GBG=1';
  const hidden = glabels('CX_GRAPHICS_BACKEND=dxvk' + savedChain);
  t.ok(glabels('CX_GRAPHICS_BACKEND=dxmt' + savedChain).includes('GbGrand'),
       'a matching backend shows the enabled chain through the grandchild');
  t.ok(!hidden.includes('GbDep'),
       'a dependent of a hidden row stays hidden even when saved on');
  t.ok(!hidden.includes('GbGrand'),
       'a grandchild stays hidden while its parent row is hidden');
  t.ok(glabels('CX_GRAPHICS_BACKEND=dxvk NOTPROTON_GBX=1').includes('GbDepX'),
       'a dependent appears once its parent row shows and is on');
  const conflict = glabels('NOTPROTON_DXVK=1 NOTPROTON_DXMT=1');
  t.ok(conflict.includes('GbExcl') && !conflict.includes('GbMatch'),
       'conflicting dxvk and dxmt switches let dxvk win over a dxmt-only row');

  const AP = JSON.stringify([
    { k: 'NOTPROTON_AP', l: 'ApRow', on: '1', off: '', dep: '', d: '',
      ap: ['816090', '2272360'] },
    { k: 'NOTPROTON_APD', l: 'ApDep', on: '1', off: '', dep: 'NOTPROTON_AP', d: '' },
    { k: 'NOTPROTON_APF', l: 'ApFree', on: '1', off: '', dep: '', d: '' },
  ]);
  const { render: AF } = panel(emit, form, undefined, { ready: '{}', feats: AP });
  const anodes = id => walk(AF({ details: details('NOTPROTON_AP=1 NOTPROTON_APD=1 %command%',
                                                 { unAppID: id }) }));
  const alabels = id => anodes(id).filter(x => x.type === 'Toggle')
    .map(x => x.props.label);
  t.ok(alabels(816090).includes('ApRow'), 'a matching game shows the row');
  t.ok(alabels(816090).includes('ApDep'),
       'the dependent appears for a matching game with its parent enabled');
  t.ok(alabels(2272360).includes('ApRow'), 'the second target shows the row');
  t.ok(!alabels(999999).includes('ApRow'), 'an unrelated game hides the row');
  t.ok(!alabels(999999).includes('ApDep'),
       'the dependent disappears for an unrelated game');
  t.ok(alabels(999999).includes('ApFree'),
       'unrestricted rows remain visible to every game');
  const big = Array.from({ length: 128 }, (_, i) => String(1000000 + i));
  const AP2 = JSON.stringify([
    { k: 'NOTPROTON_AP2', l: 'Ap128', on: '1', off: '', dep: '', d: '', ap: big },
  ]);
  const { render: AF2 } = panel(emit, form, undefined, { ready: '{}', feats: AP2 });
  const a2 = id => walk(AF2({ details: details('', { unAppID: id }) }))
    .some(x => x.type === 'Toggle' && x.props.label === 'Ap128');
  t.ok(a2(1000127), 'the 128th target matches');
  t.ok(!a2(1000128), 'the 129th target does not match');

  failed += t.failed;
}
console.log(failed ? `\n${failed} failure(s)` : '\nboth shapes pass');
process.exit(failed ? 1 : 0);
