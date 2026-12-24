@inline export function growTo(ref stream: Vec<float32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}

@inline export function growWords(ref stream: Vec<uint32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}
