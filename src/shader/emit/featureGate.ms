import { ConditionKind, FeatureCondition, conditionOf, holds, sameCondition } from "../ir";

export function negated(c: FeatureCondition): FeatureCondition {
	return c.kind == ConditionKind.Not ? c.operands[0] : conditionOf(ConditionKind.Not, [c]);
}

function includesCondition(list: FeatureCondition[], c: FeatureCondition): boolean {
	return list.some((o) => sameCondition(o, c));
}

export function sameProduct(a: FeatureCondition[], b: FeatureCondition[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (!sameCondition(a[i], b[i])) { return false; }
	}
	return true;
}

function covers(a: FeatureCondition[], b: FeatureCondition[]): boolean {
	return !a.some((c) => !includesCondition(b, c));
}

function joined(a: FeatureCondition[], b: FeatureCondition[]): FeatureCondition[] | null {
	if (a.length != b.length) { return null; }
	const own = a.filter((c) => !includesCondition(b, c));
	const other = b.filter((c) => !includesCondition(a, c));
	if (own.length != 1 || other.length != 1 || !sameCondition(other[0], negated(own[0]))) {
		return null;
	}
	return a.filter((c) => !sameCondition(c, own[0]));
}

export function featureNames(c: FeatureCondition, names: string[]): void {
	if (c.kind == ConditionKind.Feature && !names.includes(c.feature)) { names.push(c.feature); }
	for (const o of c.operands) { featureNames(o, names); }
}

function featureSets(names: string[]): string[][] {
	let sets: string[][] = [[]];
	for (const name of names) {
		const count = sets.length;
		for (let k = 0; k < count; k++) {
			let grown = sets[k].slice(0);
			grown.push(name);
			sets.push(grown);
		}
	}
	return sets;
}

function productHolds(p: FeatureCondition[], on: string[]): boolean {
	return !p.some((c) => !holds(c, on));
}

function anyHolds(products: FeatureCondition[][], on: string[]): boolean {
	return products.some((p) => productHolds(p, on));
}

function simplest(contexts: FeatureCondition[][]): FeatureCondition[][] {
	let products: FeatureCondition[][] = [];
	for (const c of contexts) { products.push(c.slice(0)); }
	let changed = true;
	while (changed) {
		changed = false;
		for (let i = 0; i < products.length && !changed; i++) {
			for (let j = 0; j < products.length && !changed; j++) {
				if (i == j) { continue; }
				const join = joined(products[i], products[j]);
				if (covers(products[i], products[j])) {
					products.splice(j, 1);
					changed = true;
				} else if (join != null) {
					products[i] = join;
					products.splice(j, 1);
					changed = true;
				}
			}
		}
	}
	let names: string[] = [];
	for (const p of products) {
		for (const c of p) { featureNames(c, names); }
	}
	const sets = featureSets(names);
	for (let i = products.length - 1; i >= 0 && products.length > 1; i--) {
		const others = products.filter((p, k) => k != i);
		let held = true;
		for (const on of sets) {
			if (productHolds(products[i], on) && !anyHolds(others, on)) { held = false; }
		}
		if (held) { products.splice(i, 1); }
	}
	let always = true;
	for (const on of sets) {
		if (!anyHolds(products, on)) { always = false; }
	}
	return always ? [[]] : products;
}

export function conjunctOf(c: FeatureCondition, gate: FeatureCondition): boolean {
	return sameCondition(c, gate) ||
		c.kind == ConditionKind.All && c.operands.some((o) => conjunctOf(o, gate));
}

export function union(a: FeatureCondition[], b: FeatureCondition[]): FeatureCondition[] {
	let all = a.slice(0);
	for (const g of b) {
		if (!includesCondition(all, g)) { all.push(g); }
	}
	return all;
}

function productCondition(p: FeatureCondition[]): FeatureCondition {
	return p.length == 1 ? p[0] : conditionOf(ConditionKind.All, p);
}

export function declarationCondition(contexts: FeatureCondition[][]): FeatureCondition {
	if (contexts.length == 0) { return conditionOf(ConditionKind.Any, []); }
	const products = simplest(contexts);
	if (products.some((p) => p.length == 0)) { return new FeatureCondition(); }
	if (products.length == 1) { return productCondition(products[0]); }
	return conditionOf(ConditionKind.Any, products.map((p) => productCondition(p)));
}
