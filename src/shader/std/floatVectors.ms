export struct Vec2f {
	x: float32;
	y: float32;
	get xx(): Vec2f { return { x: this.x, y: this.x }; }
	get xy(): Vec2f { return { x: this.x, y: this.y }; }
	get yx(): Vec2f { return { x: this.y, y: this.x }; }
	get yy(): Vec2f { return { x: this.y, y: this.y }; }
	get xxx(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get xxy(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get xyx(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get xyy(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get yxx(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get yxy(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get yyx(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get yyy(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get xxxx(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get xxxy(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get xxyx(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get xxyy(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get xyxx(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get xyxy(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get xyyx(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get xyyy(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get yxxx(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get yxxy(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get yxyx(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get yxyy(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get yyxx(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get yyxy(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get yyyx(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get yyyy(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
	get r(): float32 { return this.x; }
	get g(): float32 { return this.y; }
	get rr(): Vec2f { return { x: this.x, y: this.x }; }
	get rg(): Vec2f { return { x: this.x, y: this.y }; }
	get gr(): Vec2f { return { x: this.y, y: this.x }; }
	get gg(): Vec2f { return { x: this.y, y: this.y }; }
	get rrr(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get rrg(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get rgr(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get rgg(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get grr(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get grg(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get ggr(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get ggg(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get rrrr(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get rrrg(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get rrgr(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get rrgg(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get rgrr(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get rgrg(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get rggr(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get rggg(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get grrr(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get grrg(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get grgr(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get grgg(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get ggrr(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get ggrg(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get gggr(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get gggg(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
}

export struct Vec3f {
	x: float32;
	y: float32;
	z: float32;
	get xx(): Vec2f { return { x: this.x, y: this.x }; }
	get xy(): Vec2f { return { x: this.x, y: this.y }; }
	get xz(): Vec2f { return { x: this.x, y: this.z }; }
	get yx(): Vec2f { return { x: this.y, y: this.x }; }
	get yy(): Vec2f { return { x: this.y, y: this.y }; }
	get yz(): Vec2f { return { x: this.y, y: this.z }; }
	get zx(): Vec2f { return { x: this.z, y: this.x }; }
	get zy(): Vec2f { return { x: this.z, y: this.y }; }
	get zz(): Vec2f { return { x: this.z, y: this.z }; }
	get xxx(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get xxy(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get xxz(): Vec3f { return { x: this.x, y: this.x, z: this.z }; }
	get xyx(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get xyy(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get xyz(): Vec3f { return { x: this.x, y: this.y, z: this.z }; }
	get xzx(): Vec3f { return { x: this.x, y: this.z, z: this.x }; }
	get xzy(): Vec3f { return { x: this.x, y: this.z, z: this.y }; }
	get xzz(): Vec3f { return { x: this.x, y: this.z, z: this.z }; }
	get yxx(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get yxy(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get yxz(): Vec3f { return { x: this.y, y: this.x, z: this.z }; }
	get yyx(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get yyy(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get yyz(): Vec3f { return { x: this.y, y: this.y, z: this.z }; }
	get yzx(): Vec3f { return { x: this.y, y: this.z, z: this.x }; }
	get yzy(): Vec3f { return { x: this.y, y: this.z, z: this.y }; }
	get yzz(): Vec3f { return { x: this.y, y: this.z, z: this.z }; }
	get zxx(): Vec3f { return { x: this.z, y: this.x, z: this.x }; }
	get zxy(): Vec3f { return { x: this.z, y: this.x, z: this.y }; }
	get zxz(): Vec3f { return { x: this.z, y: this.x, z: this.z }; }
	get zyx(): Vec3f { return { x: this.z, y: this.y, z: this.x }; }
	get zyy(): Vec3f { return { x: this.z, y: this.y, z: this.y }; }
	get zyz(): Vec3f { return { x: this.z, y: this.y, z: this.z }; }
	get zzx(): Vec3f { return { x: this.z, y: this.z, z: this.x }; }
	get zzy(): Vec3f { return { x: this.z, y: this.z, z: this.y }; }
	get zzz(): Vec3f { return { x: this.z, y: this.z, z: this.z }; }
	get xxxx(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get xxxy(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get xxxz(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.z }; }
	get xxyx(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get xxyy(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get xxyz(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.z }; }
	get xxzx(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.x }; }
	get xxzy(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.y }; }
	get xxzz(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.z }; }
	get xyxx(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get xyxy(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get xyxz(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.z }; }
	get xyyx(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get xyyy(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get xyyz(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.z }; }
	get xyzx(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.x }; }
	get xyzy(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.y }; }
	get xyzz(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.z }; }
	get xzxx(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.x }; }
	get xzxy(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.y }; }
	get xzxz(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.z }; }
	get xzyx(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.x }; }
	get xzyy(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.y }; }
	get xzyz(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.z }; }
	get xzzx(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.x }; }
	get xzzy(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.y }; }
	get xzzz(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.z }; }
	get yxxx(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get yxxy(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get yxxz(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.z }; }
	get yxyx(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get yxyy(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get yxyz(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.z }; }
	get yxzx(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.x }; }
	get yxzy(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.y }; }
	get yxzz(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.z }; }
	get yyxx(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get yyxy(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get yyxz(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.z }; }
	get yyyx(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get yyyy(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
	get yyyz(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.z }; }
	get yyzx(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.x }; }
	get yyzy(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.y }; }
	get yyzz(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.z }; }
	get yzxx(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.x }; }
	get yzxy(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.y }; }
	get yzxz(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.z }; }
	get yzyx(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.x }; }
	get yzyy(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.y }; }
	get yzyz(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.z }; }
	get yzzx(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.x }; }
	get yzzy(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.y }; }
	get yzzz(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.z }; }
	get zxxx(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.x }; }
	get zxxy(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.y }; }
	get zxxz(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.z }; }
	get zxyx(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.x }; }
	get zxyy(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.y }; }
	get zxyz(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.z }; }
	get zxzx(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.x }; }
	get zxzy(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.y }; }
	get zxzz(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.z }; }
	get zyxx(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.x }; }
	get zyxy(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.y }; }
	get zyxz(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.z }; }
	get zyyx(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.x }; }
	get zyyy(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.y }; }
	get zyyz(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.z }; }
	get zyzx(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.x }; }
	get zyzy(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.y }; }
	get zyzz(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.z }; }
	get zzxx(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.x }; }
	get zzxy(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.y }; }
	get zzxz(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.z }; }
	get zzyx(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.x }; }
	get zzyy(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.y }; }
	get zzyz(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.z }; }
	get zzzx(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.x }; }
	get zzzy(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.y }; }
	get zzzz(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.z }; }
	get r(): float32 { return this.x; }
	get g(): float32 { return this.y; }
	get b(): float32 { return this.z; }
	get rr(): Vec2f { return { x: this.x, y: this.x }; }
	get rg(): Vec2f { return { x: this.x, y: this.y }; }
	get rb(): Vec2f { return { x: this.x, y: this.z }; }
	get gr(): Vec2f { return { x: this.y, y: this.x }; }
	get gg(): Vec2f { return { x: this.y, y: this.y }; }
	get gb(): Vec2f { return { x: this.y, y: this.z }; }
	get br(): Vec2f { return { x: this.z, y: this.x }; }
	get bg(): Vec2f { return { x: this.z, y: this.y }; }
	get bb(): Vec2f { return { x: this.z, y: this.z }; }
	get rrr(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get rrg(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get rrb(): Vec3f { return { x: this.x, y: this.x, z: this.z }; }
	get rgr(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get rgg(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get rgb(): Vec3f { return { x: this.x, y: this.y, z: this.z }; }
	get rbr(): Vec3f { return { x: this.x, y: this.z, z: this.x }; }
	get rbg(): Vec3f { return { x: this.x, y: this.z, z: this.y }; }
	get rbb(): Vec3f { return { x: this.x, y: this.z, z: this.z }; }
	get grr(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get grg(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get grb(): Vec3f { return { x: this.y, y: this.x, z: this.z }; }
	get ggr(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get ggg(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get ggb(): Vec3f { return { x: this.y, y: this.y, z: this.z }; }
	get gbr(): Vec3f { return { x: this.y, y: this.z, z: this.x }; }
	get gbg(): Vec3f { return { x: this.y, y: this.z, z: this.y }; }
	get gbb(): Vec3f { return { x: this.y, y: this.z, z: this.z }; }
	get brr(): Vec3f { return { x: this.z, y: this.x, z: this.x }; }
	get brg(): Vec3f { return { x: this.z, y: this.x, z: this.y }; }
	get brb(): Vec3f { return { x: this.z, y: this.x, z: this.z }; }
	get bgr(): Vec3f { return { x: this.z, y: this.y, z: this.x }; }
	get bgg(): Vec3f { return { x: this.z, y: this.y, z: this.y }; }
	get bgb(): Vec3f { return { x: this.z, y: this.y, z: this.z }; }
	get bbr(): Vec3f { return { x: this.z, y: this.z, z: this.x }; }
	get bbg(): Vec3f { return { x: this.z, y: this.z, z: this.y }; }
	get bbb(): Vec3f { return { x: this.z, y: this.z, z: this.z }; }
	get rrrr(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get rrrg(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get rrrb(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.z }; }
	get rrgr(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get rrgg(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get rrgb(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.z }; }
	get rrbr(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.x }; }
	get rrbg(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.y }; }
	get rrbb(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.z }; }
	get rgrr(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get rgrg(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get rgrb(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.z }; }
	get rggr(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get rggg(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get rggb(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.z }; }
	get rgbr(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.x }; }
	get rgbg(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.y }; }
	get rgbb(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.z }; }
	get rbrr(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.x }; }
	get rbrg(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.y }; }
	get rbrb(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.z }; }
	get rbgr(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.x }; }
	get rbgg(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.y }; }
	get rbgb(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.z }; }
	get rbbr(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.x }; }
	get rbbg(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.y }; }
	get rbbb(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.z }; }
	get grrr(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get grrg(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get grrb(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.z }; }
	get grgr(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get grgg(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get grgb(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.z }; }
	get grbr(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.x }; }
	get grbg(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.y }; }
	get grbb(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.z }; }
	get ggrr(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get ggrg(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get ggrb(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.z }; }
	get gggr(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get gggg(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
	get gggb(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.z }; }
	get ggbr(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.x }; }
	get ggbg(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.y }; }
	get ggbb(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.z }; }
	get gbrr(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.x }; }
	get gbrg(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.y }; }
	get gbrb(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.z }; }
	get gbgr(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.x }; }
	get gbgg(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.y }; }
	get gbgb(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.z }; }
	get gbbr(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.x }; }
	get gbbg(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.y }; }
	get gbbb(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.z }; }
	get brrr(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.x }; }
	get brrg(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.y }; }
	get brrb(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.z }; }
	get brgr(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.x }; }
	get brgg(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.y }; }
	get brgb(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.z }; }
	get brbr(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.x }; }
	get brbg(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.y }; }
	get brbb(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.z }; }
	get bgrr(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.x }; }
	get bgrg(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.y }; }
	get bgrb(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.z }; }
	get bggr(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.x }; }
	get bggg(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.y }; }
	get bggb(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.z }; }
	get bgbr(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.x }; }
	get bgbg(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.y }; }
	get bgbb(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.z }; }
	get bbrr(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.x }; }
	get bbrg(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.y }; }
	get bbrb(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.z }; }
	get bbgr(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.x }; }
	get bbgg(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.y }; }
	get bbgb(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.z }; }
	get bbbr(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.x }; }
	get bbbg(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.y }; }
	get bbbb(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.z }; }
}

export struct Vec4f {
	x: float32;
	y: float32;
	z: float32;
	w: float32;
	get xx(): Vec2f { return { x: this.x, y: this.x }; }
	get xy(): Vec2f { return { x: this.x, y: this.y }; }
	get xz(): Vec2f { return { x: this.x, y: this.z }; }
	get xw(): Vec2f { return { x: this.x, y: this.w }; }
	get yx(): Vec2f { return { x: this.y, y: this.x }; }
	get yy(): Vec2f { return { x: this.y, y: this.y }; }
	get yz(): Vec2f { return { x: this.y, y: this.z }; }
	get yw(): Vec2f { return { x: this.y, y: this.w }; }
	get zx(): Vec2f { return { x: this.z, y: this.x }; }
	get zy(): Vec2f { return { x: this.z, y: this.y }; }
	get zz(): Vec2f { return { x: this.z, y: this.z }; }
	get zw(): Vec2f { return { x: this.z, y: this.w }; }
	get wx(): Vec2f { return { x: this.w, y: this.x }; }
	get wy(): Vec2f { return { x: this.w, y: this.y }; }
	get wz(): Vec2f { return { x: this.w, y: this.z }; }
	get ww(): Vec2f { return { x: this.w, y: this.w }; }
	get xxx(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get xxy(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get xxz(): Vec3f { return { x: this.x, y: this.x, z: this.z }; }
	get xxw(): Vec3f { return { x: this.x, y: this.x, z: this.w }; }
	get xyx(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get xyy(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get xyz(): Vec3f { return { x: this.x, y: this.y, z: this.z }; }
	get xyw(): Vec3f { return { x: this.x, y: this.y, z: this.w }; }
	get xzx(): Vec3f { return { x: this.x, y: this.z, z: this.x }; }
	get xzy(): Vec3f { return { x: this.x, y: this.z, z: this.y }; }
	get xzz(): Vec3f { return { x: this.x, y: this.z, z: this.z }; }
	get xzw(): Vec3f { return { x: this.x, y: this.z, z: this.w }; }
	get xwx(): Vec3f { return { x: this.x, y: this.w, z: this.x }; }
	get xwy(): Vec3f { return { x: this.x, y: this.w, z: this.y }; }
	get xwz(): Vec3f { return { x: this.x, y: this.w, z: this.z }; }
	get xww(): Vec3f { return { x: this.x, y: this.w, z: this.w }; }
	get yxx(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get yxy(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get yxz(): Vec3f { return { x: this.y, y: this.x, z: this.z }; }
	get yxw(): Vec3f { return { x: this.y, y: this.x, z: this.w }; }
	get yyx(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get yyy(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get yyz(): Vec3f { return { x: this.y, y: this.y, z: this.z }; }
	get yyw(): Vec3f { return { x: this.y, y: this.y, z: this.w }; }
	get yzx(): Vec3f { return { x: this.y, y: this.z, z: this.x }; }
	get yzy(): Vec3f { return { x: this.y, y: this.z, z: this.y }; }
	get yzz(): Vec3f { return { x: this.y, y: this.z, z: this.z }; }
	get yzw(): Vec3f { return { x: this.y, y: this.z, z: this.w }; }
	get ywx(): Vec3f { return { x: this.y, y: this.w, z: this.x }; }
	get ywy(): Vec3f { return { x: this.y, y: this.w, z: this.y }; }
	get ywz(): Vec3f { return { x: this.y, y: this.w, z: this.z }; }
	get yww(): Vec3f { return { x: this.y, y: this.w, z: this.w }; }
	get zxx(): Vec3f { return { x: this.z, y: this.x, z: this.x }; }
	get zxy(): Vec3f { return { x: this.z, y: this.x, z: this.y }; }
	get zxz(): Vec3f { return { x: this.z, y: this.x, z: this.z }; }
	get zxw(): Vec3f { return { x: this.z, y: this.x, z: this.w }; }
	get zyx(): Vec3f { return { x: this.z, y: this.y, z: this.x }; }
	get zyy(): Vec3f { return { x: this.z, y: this.y, z: this.y }; }
	get zyz(): Vec3f { return { x: this.z, y: this.y, z: this.z }; }
	get zyw(): Vec3f { return { x: this.z, y: this.y, z: this.w }; }
	get zzx(): Vec3f { return { x: this.z, y: this.z, z: this.x }; }
	get zzy(): Vec3f { return { x: this.z, y: this.z, z: this.y }; }
	get zzz(): Vec3f { return { x: this.z, y: this.z, z: this.z }; }
	get zzw(): Vec3f { return { x: this.z, y: this.z, z: this.w }; }
	get zwx(): Vec3f { return { x: this.z, y: this.w, z: this.x }; }
	get zwy(): Vec3f { return { x: this.z, y: this.w, z: this.y }; }
	get zwz(): Vec3f { return { x: this.z, y: this.w, z: this.z }; }
	get zww(): Vec3f { return { x: this.z, y: this.w, z: this.w }; }
	get wxx(): Vec3f { return { x: this.w, y: this.x, z: this.x }; }
	get wxy(): Vec3f { return { x: this.w, y: this.x, z: this.y }; }
	get wxz(): Vec3f { return { x: this.w, y: this.x, z: this.z }; }
	get wxw(): Vec3f { return { x: this.w, y: this.x, z: this.w }; }
	get wyx(): Vec3f { return { x: this.w, y: this.y, z: this.x }; }
	get wyy(): Vec3f { return { x: this.w, y: this.y, z: this.y }; }
	get wyz(): Vec3f { return { x: this.w, y: this.y, z: this.z }; }
	get wyw(): Vec3f { return { x: this.w, y: this.y, z: this.w }; }
	get wzx(): Vec3f { return { x: this.w, y: this.z, z: this.x }; }
	get wzy(): Vec3f { return { x: this.w, y: this.z, z: this.y }; }
	get wzz(): Vec3f { return { x: this.w, y: this.z, z: this.z }; }
	get wzw(): Vec3f { return { x: this.w, y: this.z, z: this.w }; }
	get wwx(): Vec3f { return { x: this.w, y: this.w, z: this.x }; }
	get wwy(): Vec3f { return { x: this.w, y: this.w, z: this.y }; }
	get wwz(): Vec3f { return { x: this.w, y: this.w, z: this.z }; }
	get www(): Vec3f { return { x: this.w, y: this.w, z: this.w }; }
	get xxxx(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get xxxy(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get xxxz(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.z }; }
	get xxxw(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.w }; }
	get xxyx(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get xxyy(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get xxyz(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.z }; }
	get xxyw(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.w }; }
	get xxzx(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.x }; }
	get xxzy(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.y }; }
	get xxzz(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.z }; }
	get xxzw(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.w }; }
	get xxwx(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.x }; }
	get xxwy(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.y }; }
	get xxwz(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.z }; }
	get xxww(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.w }; }
	get xyxx(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get xyxy(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get xyxz(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.z }; }
	get xyxw(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.w }; }
	get xyyx(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get xyyy(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get xyyz(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.z }; }
	get xyyw(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.w }; }
	get xyzx(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.x }; }
	get xyzy(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.y }; }
	get xyzz(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.z }; }
	get xyzw(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.w }; }
	get xywx(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.x }; }
	get xywy(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.y }; }
	get xywz(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.z }; }
	get xyww(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.w }; }
	get xzxx(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.x }; }
	get xzxy(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.y }; }
	get xzxz(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.z }; }
	get xzxw(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.w }; }
	get xzyx(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.x }; }
	get xzyy(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.y }; }
	get xzyz(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.z }; }
	get xzyw(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.w }; }
	get xzzx(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.x }; }
	get xzzy(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.y }; }
	get xzzz(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.z }; }
	get xzzw(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.w }; }
	get xzwx(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.x }; }
	get xzwy(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.y }; }
	get xzwz(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.z }; }
	get xzww(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.w }; }
	get xwxx(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.x }; }
	get xwxy(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.y }; }
	get xwxz(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.z }; }
	get xwxw(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.w }; }
	get xwyx(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.x }; }
	get xwyy(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.y }; }
	get xwyz(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.z }; }
	get xwyw(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.w }; }
	get xwzx(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.x }; }
	get xwzy(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.y }; }
	get xwzz(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.z }; }
	get xwzw(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.w }; }
	get xwwx(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.x }; }
	get xwwy(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.y }; }
	get xwwz(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.z }; }
	get xwww(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.w }; }
	get yxxx(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get yxxy(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get yxxz(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.z }; }
	get yxxw(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.w }; }
	get yxyx(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get yxyy(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get yxyz(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.z }; }
	get yxyw(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.w }; }
	get yxzx(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.x }; }
	get yxzy(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.y }; }
	get yxzz(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.z }; }
	get yxzw(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.w }; }
	get yxwx(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.x }; }
	get yxwy(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.y }; }
	get yxwz(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.z }; }
	get yxww(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.w }; }
	get yyxx(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get yyxy(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get yyxz(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.z }; }
	get yyxw(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.w }; }
	get yyyx(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get yyyy(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
	get yyyz(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.z }; }
	get yyyw(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.w }; }
	get yyzx(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.x }; }
	get yyzy(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.y }; }
	get yyzz(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.z }; }
	get yyzw(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.w }; }
	get yywx(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.x }; }
	get yywy(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.y }; }
	get yywz(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.z }; }
	get yyww(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.w }; }
	get yzxx(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.x }; }
	get yzxy(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.y }; }
	get yzxz(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.z }; }
	get yzxw(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.w }; }
	get yzyx(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.x }; }
	get yzyy(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.y }; }
	get yzyz(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.z }; }
	get yzyw(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.w }; }
	get yzzx(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.x }; }
	get yzzy(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.y }; }
	get yzzz(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.z }; }
	get yzzw(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.w }; }
	get yzwx(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.x }; }
	get yzwy(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.y }; }
	get yzwz(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.z }; }
	get yzww(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.w }; }
	get ywxx(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.x }; }
	get ywxy(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.y }; }
	get ywxz(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.z }; }
	get ywxw(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.w }; }
	get ywyx(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.x }; }
	get ywyy(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.y }; }
	get ywyz(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.z }; }
	get ywyw(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.w }; }
	get ywzx(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.x }; }
	get ywzy(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.y }; }
	get ywzz(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.z }; }
	get ywzw(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.w }; }
	get ywwx(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.x }; }
	get ywwy(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.y }; }
	get ywwz(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.z }; }
	get ywww(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.w }; }
	get zxxx(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.x }; }
	get zxxy(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.y }; }
	get zxxz(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.z }; }
	get zxxw(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.w }; }
	get zxyx(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.x }; }
	get zxyy(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.y }; }
	get zxyz(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.z }; }
	get zxyw(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.w }; }
	get zxzx(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.x }; }
	get zxzy(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.y }; }
	get zxzz(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.z }; }
	get zxzw(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.w }; }
	get zxwx(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.x }; }
	get zxwy(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.y }; }
	get zxwz(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.z }; }
	get zxww(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.w }; }
	get zyxx(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.x }; }
	get zyxy(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.y }; }
	get zyxz(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.z }; }
	get zyxw(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.w }; }
	get zyyx(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.x }; }
	get zyyy(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.y }; }
	get zyyz(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.z }; }
	get zyyw(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.w }; }
	get zyzx(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.x }; }
	get zyzy(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.y }; }
	get zyzz(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.z }; }
	get zyzw(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.w }; }
	get zywx(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.x }; }
	get zywy(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.y }; }
	get zywz(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.z }; }
	get zyww(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.w }; }
	get zzxx(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.x }; }
	get zzxy(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.y }; }
	get zzxz(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.z }; }
	get zzxw(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.w }; }
	get zzyx(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.x }; }
	get zzyy(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.y }; }
	get zzyz(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.z }; }
	get zzyw(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.w }; }
	get zzzx(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.x }; }
	get zzzy(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.y }; }
	get zzzz(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.z }; }
	get zzzw(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.w }; }
	get zzwx(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.x }; }
	get zzwy(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.y }; }
	get zzwz(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.z }; }
	get zzww(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.w }; }
	get zwxx(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.x }; }
	get zwxy(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.y }; }
	get zwxz(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.z }; }
	get zwxw(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.w }; }
	get zwyx(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.x }; }
	get zwyy(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.y }; }
	get zwyz(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.z }; }
	get zwyw(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.w }; }
	get zwzx(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.x }; }
	get zwzy(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.y }; }
	get zwzz(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.z }; }
	get zwzw(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.w }; }
	get zwwx(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.x }; }
	get zwwy(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.y }; }
	get zwwz(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.z }; }
	get zwww(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.w }; }
	get wxxx(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.x }; }
	get wxxy(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.y }; }
	get wxxz(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.z }; }
	get wxxw(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.w }; }
	get wxyx(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.x }; }
	get wxyy(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.y }; }
	get wxyz(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.z }; }
	get wxyw(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.w }; }
	get wxzx(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.x }; }
	get wxzy(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.y }; }
	get wxzz(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.z }; }
	get wxzw(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.w }; }
	get wxwx(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.x }; }
	get wxwy(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.y }; }
	get wxwz(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.z }; }
	get wxww(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.w }; }
	get wyxx(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.x }; }
	get wyxy(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.y }; }
	get wyxz(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.z }; }
	get wyxw(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.w }; }
	get wyyx(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.x }; }
	get wyyy(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.y }; }
	get wyyz(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.z }; }
	get wyyw(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.w }; }
	get wyzx(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.x }; }
	get wyzy(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.y }; }
	get wyzz(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.z }; }
	get wyzw(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.w }; }
	get wywx(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.x }; }
	get wywy(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.y }; }
	get wywz(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.z }; }
	get wyww(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.w }; }
	get wzxx(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.x }; }
	get wzxy(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.y }; }
	get wzxz(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.z }; }
	get wzxw(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.w }; }
	get wzyx(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.x }; }
	get wzyy(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.y }; }
	get wzyz(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.z }; }
	get wzyw(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.w }; }
	get wzzx(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.x }; }
	get wzzy(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.y }; }
	get wzzz(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.z }; }
	get wzzw(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.w }; }
	get wzwx(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.x }; }
	get wzwy(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.y }; }
	get wzwz(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.z }; }
	get wzww(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.w }; }
	get wwxx(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.x }; }
	get wwxy(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.y }; }
	get wwxz(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.z }; }
	get wwxw(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.w }; }
	get wwyx(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.x }; }
	get wwyy(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.y }; }
	get wwyz(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.z }; }
	get wwyw(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.w }; }
	get wwzx(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.x }; }
	get wwzy(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.y }; }
	get wwzz(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.z }; }
	get wwzw(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.w }; }
	get wwwx(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.x }; }
	get wwwy(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.y }; }
	get wwwz(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.z }; }
	get wwww(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.w }; }
	get r(): float32 { return this.x; }
	get g(): float32 { return this.y; }
	get b(): float32 { return this.z; }
	get a(): float32 { return this.w; }
	get rr(): Vec2f { return { x: this.x, y: this.x }; }
	get rg(): Vec2f { return { x: this.x, y: this.y }; }
	get rb(): Vec2f { return { x: this.x, y: this.z }; }
	get ra(): Vec2f { return { x: this.x, y: this.w }; }
	get gr(): Vec2f { return { x: this.y, y: this.x }; }
	get gg(): Vec2f { return { x: this.y, y: this.y }; }
	get gb(): Vec2f { return { x: this.y, y: this.z }; }
	get ga(): Vec2f { return { x: this.y, y: this.w }; }
	get br(): Vec2f { return { x: this.z, y: this.x }; }
	get bg(): Vec2f { return { x: this.z, y: this.y }; }
	get bb(): Vec2f { return { x: this.z, y: this.z }; }
	get ba(): Vec2f { return { x: this.z, y: this.w }; }
	get ar(): Vec2f { return { x: this.w, y: this.x }; }
	get ag(): Vec2f { return { x: this.w, y: this.y }; }
	get ab(): Vec2f { return { x: this.w, y: this.z }; }
	get aa(): Vec2f { return { x: this.w, y: this.w }; }
	get rrr(): Vec3f { return { x: this.x, y: this.x, z: this.x }; }
	get rrg(): Vec3f { return { x: this.x, y: this.x, z: this.y }; }
	get rrb(): Vec3f { return { x: this.x, y: this.x, z: this.z }; }
	get rra(): Vec3f { return { x: this.x, y: this.x, z: this.w }; }
	get rgr(): Vec3f { return { x: this.x, y: this.y, z: this.x }; }
	get rgg(): Vec3f { return { x: this.x, y: this.y, z: this.y }; }
	get rgb(): Vec3f { return { x: this.x, y: this.y, z: this.z }; }
	get rga(): Vec3f { return { x: this.x, y: this.y, z: this.w }; }
	get rbr(): Vec3f { return { x: this.x, y: this.z, z: this.x }; }
	get rbg(): Vec3f { return { x: this.x, y: this.z, z: this.y }; }
	get rbb(): Vec3f { return { x: this.x, y: this.z, z: this.z }; }
	get rba(): Vec3f { return { x: this.x, y: this.z, z: this.w }; }
	get rar(): Vec3f { return { x: this.x, y: this.w, z: this.x }; }
	get rag(): Vec3f { return { x: this.x, y: this.w, z: this.y }; }
	get rab(): Vec3f { return { x: this.x, y: this.w, z: this.z }; }
	get raa(): Vec3f { return { x: this.x, y: this.w, z: this.w }; }
	get grr(): Vec3f { return { x: this.y, y: this.x, z: this.x }; }
	get grg(): Vec3f { return { x: this.y, y: this.x, z: this.y }; }
	get grb(): Vec3f { return { x: this.y, y: this.x, z: this.z }; }
	get gra(): Vec3f { return { x: this.y, y: this.x, z: this.w }; }
	get ggr(): Vec3f { return { x: this.y, y: this.y, z: this.x }; }
	get ggg(): Vec3f { return { x: this.y, y: this.y, z: this.y }; }
	get ggb(): Vec3f { return { x: this.y, y: this.y, z: this.z }; }
	get gga(): Vec3f { return { x: this.y, y: this.y, z: this.w }; }
	get gbr(): Vec3f { return { x: this.y, y: this.z, z: this.x }; }
	get gbg(): Vec3f { return { x: this.y, y: this.z, z: this.y }; }
	get gbb(): Vec3f { return { x: this.y, y: this.z, z: this.z }; }
	get gba(): Vec3f { return { x: this.y, y: this.z, z: this.w }; }
	get gar(): Vec3f { return { x: this.y, y: this.w, z: this.x }; }
	get gag(): Vec3f { return { x: this.y, y: this.w, z: this.y }; }
	get gab(): Vec3f { return { x: this.y, y: this.w, z: this.z }; }
	get gaa(): Vec3f { return { x: this.y, y: this.w, z: this.w }; }
	get brr(): Vec3f { return { x: this.z, y: this.x, z: this.x }; }
	get brg(): Vec3f { return { x: this.z, y: this.x, z: this.y }; }
	get brb(): Vec3f { return { x: this.z, y: this.x, z: this.z }; }
	get bra(): Vec3f { return { x: this.z, y: this.x, z: this.w }; }
	get bgr(): Vec3f { return { x: this.z, y: this.y, z: this.x }; }
	get bgg(): Vec3f { return { x: this.z, y: this.y, z: this.y }; }
	get bgb(): Vec3f { return { x: this.z, y: this.y, z: this.z }; }
	get bga(): Vec3f { return { x: this.z, y: this.y, z: this.w }; }
	get bbr(): Vec3f { return { x: this.z, y: this.z, z: this.x }; }
	get bbg(): Vec3f { return { x: this.z, y: this.z, z: this.y }; }
	get bbb(): Vec3f { return { x: this.z, y: this.z, z: this.z }; }
	get bba(): Vec3f { return { x: this.z, y: this.z, z: this.w }; }
	get bar(): Vec3f { return { x: this.z, y: this.w, z: this.x }; }
	get bag(): Vec3f { return { x: this.z, y: this.w, z: this.y }; }
	get bab(): Vec3f { return { x: this.z, y: this.w, z: this.z }; }
	get baa(): Vec3f { return { x: this.z, y: this.w, z: this.w }; }
	get arr(): Vec3f { return { x: this.w, y: this.x, z: this.x }; }
	get arg(): Vec3f { return { x: this.w, y: this.x, z: this.y }; }
	get arb(): Vec3f { return { x: this.w, y: this.x, z: this.z }; }
	get ara(): Vec3f { return { x: this.w, y: this.x, z: this.w }; }
	get agr(): Vec3f { return { x: this.w, y: this.y, z: this.x }; }
	get agg(): Vec3f { return { x: this.w, y: this.y, z: this.y }; }
	get agb(): Vec3f { return { x: this.w, y: this.y, z: this.z }; }
	get aga(): Vec3f { return { x: this.w, y: this.y, z: this.w }; }
	get abr(): Vec3f { return { x: this.w, y: this.z, z: this.x }; }
	get abg(): Vec3f { return { x: this.w, y: this.z, z: this.y }; }
	get abb(): Vec3f { return { x: this.w, y: this.z, z: this.z }; }
	get aba(): Vec3f { return { x: this.w, y: this.z, z: this.w }; }
	get aar(): Vec3f { return { x: this.w, y: this.w, z: this.x }; }
	get aag(): Vec3f { return { x: this.w, y: this.w, z: this.y }; }
	get aab(): Vec3f { return { x: this.w, y: this.w, z: this.z }; }
	get aaa(): Vec3f { return { x: this.w, y: this.w, z: this.w }; }
	get rrrr(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.x }; }
	get rrrg(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.y }; }
	get rrrb(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.z }; }
	get rrra(): Vec4f { return { x: this.x, y: this.x, z: this.x, w: this.w }; }
	get rrgr(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.x }; }
	get rrgg(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.y }; }
	get rrgb(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.z }; }
	get rrga(): Vec4f { return { x: this.x, y: this.x, z: this.y, w: this.w }; }
	get rrbr(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.x }; }
	get rrbg(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.y }; }
	get rrbb(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.z }; }
	get rrba(): Vec4f { return { x: this.x, y: this.x, z: this.z, w: this.w }; }
	get rrar(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.x }; }
	get rrag(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.y }; }
	get rrab(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.z }; }
	get rraa(): Vec4f { return { x: this.x, y: this.x, z: this.w, w: this.w }; }
	get rgrr(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.x }; }
	get rgrg(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.y }; }
	get rgrb(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.z }; }
	get rgra(): Vec4f { return { x: this.x, y: this.y, z: this.x, w: this.w }; }
	get rggr(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.x }; }
	get rggg(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.y }; }
	get rggb(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.z }; }
	get rgga(): Vec4f { return { x: this.x, y: this.y, z: this.y, w: this.w }; }
	get rgbr(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.x }; }
	get rgbg(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.y }; }
	get rgbb(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.z }; }
	get rgba(): Vec4f { return { x: this.x, y: this.y, z: this.z, w: this.w }; }
	get rgar(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.x }; }
	get rgag(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.y }; }
	get rgab(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.z }; }
	get rgaa(): Vec4f { return { x: this.x, y: this.y, z: this.w, w: this.w }; }
	get rbrr(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.x }; }
	get rbrg(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.y }; }
	get rbrb(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.z }; }
	get rbra(): Vec4f { return { x: this.x, y: this.z, z: this.x, w: this.w }; }
	get rbgr(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.x }; }
	get rbgg(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.y }; }
	get rbgb(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.z }; }
	get rbga(): Vec4f { return { x: this.x, y: this.z, z: this.y, w: this.w }; }
	get rbbr(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.x }; }
	get rbbg(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.y }; }
	get rbbb(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.z }; }
	get rbba(): Vec4f { return { x: this.x, y: this.z, z: this.z, w: this.w }; }
	get rbar(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.x }; }
	get rbag(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.y }; }
	get rbab(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.z }; }
	get rbaa(): Vec4f { return { x: this.x, y: this.z, z: this.w, w: this.w }; }
	get rarr(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.x }; }
	get rarg(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.y }; }
	get rarb(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.z }; }
	get rara(): Vec4f { return { x: this.x, y: this.w, z: this.x, w: this.w }; }
	get ragr(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.x }; }
	get ragg(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.y }; }
	get ragb(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.z }; }
	get raga(): Vec4f { return { x: this.x, y: this.w, z: this.y, w: this.w }; }
	get rabr(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.x }; }
	get rabg(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.y }; }
	get rabb(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.z }; }
	get raba(): Vec4f { return { x: this.x, y: this.w, z: this.z, w: this.w }; }
	get raar(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.x }; }
	get raag(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.y }; }
	get raab(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.z }; }
	get raaa(): Vec4f { return { x: this.x, y: this.w, z: this.w, w: this.w }; }
	get grrr(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.x }; }
	get grrg(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.y }; }
	get grrb(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.z }; }
	get grra(): Vec4f { return { x: this.y, y: this.x, z: this.x, w: this.w }; }
	get grgr(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.x }; }
	get grgg(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.y }; }
	get grgb(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.z }; }
	get grga(): Vec4f { return { x: this.y, y: this.x, z: this.y, w: this.w }; }
	get grbr(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.x }; }
	get grbg(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.y }; }
	get grbb(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.z }; }
	get grba(): Vec4f { return { x: this.y, y: this.x, z: this.z, w: this.w }; }
	get grar(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.x }; }
	get grag(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.y }; }
	get grab(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.z }; }
	get graa(): Vec4f { return { x: this.y, y: this.x, z: this.w, w: this.w }; }
	get ggrr(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.x }; }
	get ggrg(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.y }; }
	get ggrb(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.z }; }
	get ggra(): Vec4f { return { x: this.y, y: this.y, z: this.x, w: this.w }; }
	get gggr(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.x }; }
	get gggg(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.y }; }
	get gggb(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.z }; }
	get ggga(): Vec4f { return { x: this.y, y: this.y, z: this.y, w: this.w }; }
	get ggbr(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.x }; }
	get ggbg(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.y }; }
	get ggbb(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.z }; }
	get ggba(): Vec4f { return { x: this.y, y: this.y, z: this.z, w: this.w }; }
	get ggar(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.x }; }
	get ggag(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.y }; }
	get ggab(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.z }; }
	get ggaa(): Vec4f { return { x: this.y, y: this.y, z: this.w, w: this.w }; }
	get gbrr(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.x }; }
	get gbrg(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.y }; }
	get gbrb(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.z }; }
	get gbra(): Vec4f { return { x: this.y, y: this.z, z: this.x, w: this.w }; }
	get gbgr(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.x }; }
	get gbgg(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.y }; }
	get gbgb(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.z }; }
	get gbga(): Vec4f { return { x: this.y, y: this.z, z: this.y, w: this.w }; }
	get gbbr(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.x }; }
	get gbbg(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.y }; }
	get gbbb(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.z }; }
	get gbba(): Vec4f { return { x: this.y, y: this.z, z: this.z, w: this.w }; }
	get gbar(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.x }; }
	get gbag(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.y }; }
	get gbab(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.z }; }
	get gbaa(): Vec4f { return { x: this.y, y: this.z, z: this.w, w: this.w }; }
	get garr(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.x }; }
	get garg(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.y }; }
	get garb(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.z }; }
	get gara(): Vec4f { return { x: this.y, y: this.w, z: this.x, w: this.w }; }
	get gagr(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.x }; }
	get gagg(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.y }; }
	get gagb(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.z }; }
	get gaga(): Vec4f { return { x: this.y, y: this.w, z: this.y, w: this.w }; }
	get gabr(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.x }; }
	get gabg(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.y }; }
	get gabb(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.z }; }
	get gaba(): Vec4f { return { x: this.y, y: this.w, z: this.z, w: this.w }; }
	get gaar(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.x }; }
	get gaag(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.y }; }
	get gaab(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.z }; }
	get gaaa(): Vec4f { return { x: this.y, y: this.w, z: this.w, w: this.w }; }
	get brrr(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.x }; }
	get brrg(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.y }; }
	get brrb(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.z }; }
	get brra(): Vec4f { return { x: this.z, y: this.x, z: this.x, w: this.w }; }
	get brgr(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.x }; }
	get brgg(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.y }; }
	get brgb(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.z }; }
	get brga(): Vec4f { return { x: this.z, y: this.x, z: this.y, w: this.w }; }
	get brbr(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.x }; }
	get brbg(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.y }; }
	get brbb(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.z }; }
	get brba(): Vec4f { return { x: this.z, y: this.x, z: this.z, w: this.w }; }
	get brar(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.x }; }
	get brag(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.y }; }
	get brab(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.z }; }
	get braa(): Vec4f { return { x: this.z, y: this.x, z: this.w, w: this.w }; }
	get bgrr(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.x }; }
	get bgrg(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.y }; }
	get bgrb(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.z }; }
	get bgra(): Vec4f { return { x: this.z, y: this.y, z: this.x, w: this.w }; }
	get bggr(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.x }; }
	get bggg(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.y }; }
	get bggb(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.z }; }
	get bgga(): Vec4f { return { x: this.z, y: this.y, z: this.y, w: this.w }; }
	get bgbr(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.x }; }
	get bgbg(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.y }; }
	get bgbb(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.z }; }
	get bgba(): Vec4f { return { x: this.z, y: this.y, z: this.z, w: this.w }; }
	get bgar(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.x }; }
	get bgag(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.y }; }
	get bgab(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.z }; }
	get bgaa(): Vec4f { return { x: this.z, y: this.y, z: this.w, w: this.w }; }
	get bbrr(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.x }; }
	get bbrg(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.y }; }
	get bbrb(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.z }; }
	get bbra(): Vec4f { return { x: this.z, y: this.z, z: this.x, w: this.w }; }
	get bbgr(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.x }; }
	get bbgg(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.y }; }
	get bbgb(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.z }; }
	get bbga(): Vec4f { return { x: this.z, y: this.z, z: this.y, w: this.w }; }
	get bbbr(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.x }; }
	get bbbg(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.y }; }
	get bbbb(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.z }; }
	get bbba(): Vec4f { return { x: this.z, y: this.z, z: this.z, w: this.w }; }
	get bbar(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.x }; }
	get bbag(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.y }; }
	get bbab(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.z }; }
	get bbaa(): Vec4f { return { x: this.z, y: this.z, z: this.w, w: this.w }; }
	get barr(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.x }; }
	get barg(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.y }; }
	get barb(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.z }; }
	get bara(): Vec4f { return { x: this.z, y: this.w, z: this.x, w: this.w }; }
	get bagr(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.x }; }
	get bagg(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.y }; }
	get bagb(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.z }; }
	get baga(): Vec4f { return { x: this.z, y: this.w, z: this.y, w: this.w }; }
	get babr(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.x }; }
	get babg(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.y }; }
	get babb(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.z }; }
	get baba(): Vec4f { return { x: this.z, y: this.w, z: this.z, w: this.w }; }
	get baar(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.x }; }
	get baag(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.y }; }
	get baab(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.z }; }
	get baaa(): Vec4f { return { x: this.z, y: this.w, z: this.w, w: this.w }; }
	get arrr(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.x }; }
	get arrg(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.y }; }
	get arrb(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.z }; }
	get arra(): Vec4f { return { x: this.w, y: this.x, z: this.x, w: this.w }; }
	get argr(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.x }; }
	get argg(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.y }; }
	get argb(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.z }; }
	get arga(): Vec4f { return { x: this.w, y: this.x, z: this.y, w: this.w }; }
	get arbr(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.x }; }
	get arbg(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.y }; }
	get arbb(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.z }; }
	get arba(): Vec4f { return { x: this.w, y: this.x, z: this.z, w: this.w }; }
	get arar(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.x }; }
	get arag(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.y }; }
	get arab(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.z }; }
	get araa(): Vec4f { return { x: this.w, y: this.x, z: this.w, w: this.w }; }
	get agrr(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.x }; }
	get agrg(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.y }; }
	get agrb(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.z }; }
	get agra(): Vec4f { return { x: this.w, y: this.y, z: this.x, w: this.w }; }
	get aggr(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.x }; }
	get aggg(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.y }; }
	get aggb(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.z }; }
	get agga(): Vec4f { return { x: this.w, y: this.y, z: this.y, w: this.w }; }
	get agbr(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.x }; }
	get agbg(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.y }; }
	get agbb(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.z }; }
	get agba(): Vec4f { return { x: this.w, y: this.y, z: this.z, w: this.w }; }
	get agar(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.x }; }
	get agag(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.y }; }
	get agab(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.z }; }
	get agaa(): Vec4f { return { x: this.w, y: this.y, z: this.w, w: this.w }; }
	get abrr(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.x }; }
	get abrg(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.y }; }
	get abrb(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.z }; }
	get abra(): Vec4f { return { x: this.w, y: this.z, z: this.x, w: this.w }; }
	get abgr(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.x }; }
	get abgg(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.y }; }
	get abgb(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.z }; }
	get abga(): Vec4f { return { x: this.w, y: this.z, z: this.y, w: this.w }; }
	get abbr(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.x }; }
	get abbg(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.y }; }
	get abbb(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.z }; }
	get abba(): Vec4f { return { x: this.w, y: this.z, z: this.z, w: this.w }; }
	get abar(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.x }; }
	get abag(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.y }; }
	get abab(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.z }; }
	get abaa(): Vec4f { return { x: this.w, y: this.z, z: this.w, w: this.w }; }
	get aarr(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.x }; }
	get aarg(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.y }; }
	get aarb(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.z }; }
	get aara(): Vec4f { return { x: this.w, y: this.w, z: this.x, w: this.w }; }
	get aagr(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.x }; }
	get aagg(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.y }; }
	get aagb(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.z }; }
	get aaga(): Vec4f { return { x: this.w, y: this.w, z: this.y, w: this.w }; }
	get aabr(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.x }; }
	get aabg(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.y }; }
	get aabb(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.z }; }
	get aaba(): Vec4f { return { x: this.w, y: this.w, z: this.z, w: this.w }; }
	get aaar(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.x }; }
	get aaag(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.y }; }
	get aaab(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.z }; }
	get aaaa(): Vec4f { return { x: this.w, y: this.w, z: this.w, w: this.w }; }
}
