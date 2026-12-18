import TileProof.DSL

/-!
# What `tile_kernel` refuses

Each kernel below has one mistake, and `#guard_msgs` pins the error
`tile_kernel` reports for it, so the build fails if a check goes missing or its
message changes.
-/

namespace TileProof.DSLErrors

open TileProof

/-- error: unknown tile acx -/
#guard_msgs in
tile_kernel typo [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  let acc := x[pid 0 * B +: B, 0 +: B]
  out[pid 0 * B +: B, 0 +: B] := acx

/-- error: store into the block: expected B × 1, got B × B -/
#guard_msgs in
tile_kernel storeShape [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  let t := x[pid 0 * B +: B, 0 +: B]
  out[pid 0 * B +: B, 0 +: 1] := t

/-- error: dotT of B × B and B × C -/
#guard_msgs in
tile_kernel innerWidth [B C] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  let a := x[0 +: B, 0 +: B]
  let b := x[0 +: B, 0 +: C]
  out[0 +: B, 0 +: B] := dotT a b

/-- error: updating acc: expected B × B, got B × 1 -/
#guard_msgs in
tile_kernel carried [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  let acc := zeros [B, B]
  for k in range(0, N, B) do
    acc := rowSum (acc + x[0 +: B, k +: B])
  out[0 +: B, 0 +: B] := acc

/-- error: acc isn't bound; write let acc := … first -/
#guard_msgs in
tile_kernel noLet [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  acc := x[0 +: B, 0 +: B]
  out[0 +: B, 0 +: B] := acc

/-- error: acc is already bound; to update it write acc := … -/
#guard_msgs in
tile_kernel rebind [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  let acc := x[0 +: B, 0 +: B]
  let acc := acc + acc
  out[0 +: B, 0 +: B] := acc

/-- error: x is a matrix; load a block of it, x[r +: br, c +: bc] -/
#guard_msgs in
tile_kernel matAsTile [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  out[0 +: B, 0 +: B] := x

/-- error: a tile dimension must be a number or a block size, and N is not a block size -/
#guard_msgs in
tile_kernel sizeAsBlock [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  out[0 +: B, 0 +: N] := x[0 +: B, 0 +: N]

/-- error: y is not a matrix argument of this kernel -/
#guard_msgs in
tile_kernel unknownMat [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  out[0 +: B, 0 +: B] := y[0 +: B, 0 +: B]

/-- error: a launch grid can't use program ids -/
#guard_msgs in
tile_kernel pidInGrid [B] (x : [N, N]) (out : [N, N]) where
  grid (pid 0, 1)
  out[0 +: B, 0 +: B] := x[0 +: B, 0 +: B]

/-- error: unknown tile t -/
#guard_msgs in
tile_kernel loopScope [B] (x : [N, N]) (out : [N, N]) where
  grid (cdiv N B, 1)
  for k in range(0, N, B) do
    let t := x[0 +: B, k +: B]
  out[0 +: B, 0 +: B] := t

end TileProof.DSLErrors
