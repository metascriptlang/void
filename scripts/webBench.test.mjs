import { test } from 'node:test';
import assert from 'node:assert/strict';
import { benchRows, flowOf, flowTimes, moduleOf, pageFor } from './webBench.mjs';

test('benchRows keeps the name value rows of a console log and drops the rest', () => {
	const logs = [
		'ui.nodes 20000',
		'ui.present.ms 3.25\r',
		'warning: something',
		'ui.draws 7\nui.uploadBytes 1.5e+06',
		'EXCEPTION boom',
		'ui.firstPaint.ms -0.5',
		'RENDERER ANGLE (NVIDIA)',
		'ui.bad 12abc',
	];
	assert.deepEqual(benchRows(logs), ['ui.nodes 20000', 'ui.present.ms 3.25', 'ui.draws 7', 'ui.uploadBytes 1.5e+06', 'ui.firstPaint.ms -0.5']);
});

test('pageFor loads the scene script', () => {
	assert.match(pageFor('Ui'), /src="benchUi\.js"/);
});

test('pageFor on the js target fetches the scene files into voidAssets before the bundle', () => {
	const page = pageFor('Editor', true);
	assert.match(page, /window\.voidAssets = /);
	assert.match(page, /"tests\/fonts\/NotoColorEmoji-subset\.ttf"/);
	assert.match(page, /script\.src = 'benchEditor\.js'/);
});

test('moduleOf reads the module back from the name msc gives a function', () => {
	assert.equal(moduleOf('layoutLine__srcZvoid2dZtextU4CayoutOms_u0'), 'src/void2d/textLayout.ms');
	assert.equal(moduleOf('rasterize__srcZvoid2dZtrueU54ypeZrasterizeOms_u2'), 'src/void2d/trueType/rasterize.ms');
	assert.equal(moduleOf('surfaceUse__srcZwebgpuZjsZbackendOjms'), 'src/webgpu/js/backend.jms');
	assert.equal(moduleOf('(program)'), null);
});

test('flowOf puts each module in its flow and the rest in other', () => {
	assert.equal(flowOf('present__srcZvoid2dZsceneOms_u0'), 'walk');
	assert.equal(flowOf('layoutLine__srcZvoid2dZtextU4CayoutOms_u0'), 'layout');
	assert.equal(flowOf('rasterize__srcZvoid2dZtrueU54ypeZrasterizeOms_u2'), 'shaping');
	assert.equal(flowOf('replay__srcZvoid2dZbatcherOms'), 'upload');
	assert.equal(flowOf('msDefect__SstdZcoreZsystemZindexOjms_u0'), 'other');
	assert.equal(flowOf('wasm-function[12]'), 'other');
});

test('flowTimes charges each sample until the next one', () => {
	const profile = {
		nodes: [
			{ id: 1, callFrame: { functionName: '(idle)' } },
			{ id: 2, callFrame: { functionName: 'present__srcZvoid2dZsceneOms_u0' } },
			{ id: 3, callFrame: { functionName: 'layoutLine__srcZvoid2dZtextU4CayoutOms_u0' } },
		],
		samples: [2, 3, 1, 2],
		timeDeltas: [0, 1000, 3000, 500],
	};
	assert.deepEqual(flowTimes(profile), { walk: 1, layout: 3, shaping: 0, upload: 0, other: 0, idle: 0.5 });
});
