export struct Edge {
	x0: float32;
	y0: float32;
	x1: float32;
	y1: float32;
	invert: boolean;
}

function edgeBefore(a: Edge, b: Edge): boolean {
	return a.y0 < b.y0;
}

function swapEdges(edges: Edge[], a: int32, b: int32): void {
	const t = edges[a];
	edges[a] = edges[b];
	edges[b] = t;
}

export function insertionSortEdges(edges: Edge[], n: int32): void {
	for (let i: int32 = 1; i < n; i++) {
		const t = edges[i];
		let j = i;
		while (j > 0) {
			if (!edgeBefore(t, edges[j - 1])) {
				break;
			}
			edges[j] = edges[j - 1];
			j -= 1;
		}
		if (i != j) {
			edges[j] = t;
		}
	}
}

export function quicksortEdges(edges: Edge[], first: int32, count: int32): void {
	let p = first;
	let n = count;
	while (n > 12) {
		const m = n >> 1;
		const c01 = edgeBefore(edges[p], edges[p + m]);
		const c12 = edgeBefore(edges[p + m], edges[p + n - 1]);
		if (c01 != c12) {
			const c = edgeBefore(edges[p], edges[p + n - 1]);
			const z = (c == c12) ? 0 : n - 1;
			swapEdges(edges, p + z, p + m);
		}
		swapEdges(edges, p, p + m);
		let i: int32 = 1;
		let j: int32 = n - 1;
		while (true) {
			while (edgeBefore(edges[p + i], edges[p])) {
				i += 1;
			}
			while (edgeBefore(edges[p], edges[p + j])) {
				j -= 1;
			}
			if (i >= j) {
				break;
			}
			swapEdges(edges, p + i, p + j);
			i += 1;
			j -= 1;
		}
		if (j < n - i) {
			quicksortEdges(edges, p, j);
			p += i;
			n -= i;
		} else {
			quicksortEdges(edges, p + i, n - i);
			n = j;
		}
	}
}
