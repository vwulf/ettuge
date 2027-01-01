/-!
# Metal: programs on the Mac's GPU

Metal is Apple's way to its GPUs. This binds the few parts that computing needs, in `IO`:

| | |
|---|---|
| `open'` | the GPU. Fails where there is none, so on every machine but a Mac |
| `Device.compile source names` | kernels, from source in Metal's own language |
| `Device.alloc bytes`, `Buffer.write`, `Buffer.read` | memory that the CPU and the GPU both see. Nothing is copied between them |
| `Device.slots bytes per`, `Slots.take` | many buffers of one size, as places in a few large ones |
| `Device.run kernel args consts groups perGroup` | adds a call of a kernel to the commands |
| `Device.commit` | sends the commands so far, and does not wait |
| `Device.wait` | sends them, and waits until all are done |

Calls run in the order they were added, and each sees what the ones before it wrote. With `ordered := false` a call
may run at the same time as those before it, back to the last ordered one: that is for calls that do not touch each other's results. The CPU may touch a
buffer only when no command that uses it is on its way: that is up to the caller, and `wait` makes sure of it. Dropping
a buffer is always safe, since commands keep theirs until they are done. Any thread may
make and fill buffers.

For a thousand buffers, use `Slots`. Metal prepares each buffer that a command uses, and on a GPU with a thousand of
them, that took longer than the work.

What a kernel does is not known to Lean. Say it as a definition, and test the two against each other.

`c/ele_metal.c` loads Metal when it is first asked for, so nothing has to be linked, and
programs that use this build on Linux too. Core Lean only.
-/

namespace Ele.Metal

opaque DevicePointed : NonemptyType
/-- A GPU, and the commands being collected for it. -/
def Device : Type := DevicePointed.type
instance : Nonempty Device := DevicePointed.property

opaque BufferPointed : NonemptyType
/-- Memory that both sides see; freed when neither Lean nor a command refers to it. -/
def Buffer : Type := BufferPointed.type
instance : Nonempty Buffer := BufferPointed.property

opaque SlotsPointed : NonemptyType
/-- Places of one size in a few large buffers. -/
def Slots : Type := SlotsPointed.type
instance : Nonempty Slots := SlotsPointed.property

opaque KernelPointed : NonemptyType
def Kernel : Type := KernelPointed.type
instance : Nonempty Kernel := KernelPointed.property

/-- The machine's GPU. -/
@[extern "ele_metal_open"] opaque open' : IO Device

namespace Device

@[extern "ele_metal_name"] opaque name (d : @& Device) : IO String
/-- How many bytes of buffers the system advises to use at once. -/
@[extern "ele_metal_room"] opaque room (d : @& Device) : IO UInt64
/-- The longest buffer it can make, in bytes. -/
@[extern "ele_metal_longest"] opaque longest (d : @& Device) : IO UInt64
/-- A buffer of zeros. -/
@[extern "ele_metal_alloc"] opaque alloc (d : @& Device) (bytes : UInt64) : IO Buffer
/-- For buffers of `bytes` bytes each, `per` of them in one of Metal's. -/
@[extern "ele_metal_slots_new"] opaque slots (d : @& Device) (bytes per : UInt64) : IO Slots
/-- The kernels with these names, in this order. Sums are not reordered to be faster. -/
@[extern "ele_metal_compile"] opaque compile (d : @& Device) (source : @& String) (names : @& Array String) : IO (Array Kernel)
/-- Add a call. `args` are buffers, each from an offset in bytes, bound from index 0. The bytes of `consts`
(at most 4096) are bound after them. `groupsX × groupsY` groups run, of `perGroup` threads each. Unless `ordered`,
the call need not wait for those before it. -/
@[extern "ele_metal_run"] opaque run (d : @& Device) (k : @& Kernel) (args : @& Array (Buffer × Nat)) (consts : @& ByteArray)
  (groupsX groupsY perGroup : UInt64) (ordered : Bool := true) : IO Unit
@[extern "ele_metal_commit"] opaque commit (d : @& Device) : IO Unit
/-- Fails if any of the commands did. -/
@[extern "ele_metal_wait"] opaque wait (d : @& Device) : IO Unit
/-- For how many nanoseconds the GPU has worked on the commands that were waited for. -/
@[extern "ele_metal_busy"] opaque busy (d : @& Device) : IO UInt64

end Device

/-- The `i`-th of Metal's buffers, whole, if there are so many yet: for a kernel that finds a place itself. It has the places
from `i * per` on, each `bytes` long but rounded up to a multiple of 256. -/
@[extern "ele_metal_whole"] opaque Slots.whole (s : @& Slots) (i : UInt64) : IO (Option Buffer)
/-- A buffer, with whatever was in it before. When it is dropped its place is used again, once a `wait` that began later is
over. Until then a new one takes another place, so there can be more places than buffers in use. -/
@[extern "ele_metal_take"] opaque Slots.take (s : @& Slots) : IO Buffer

/-- How many threads of this kernel run in step (its SIMD width). -/
@[extern "ele_metal_width"] opaque Kernel.width (k : @& Kernel) : UInt64

namespace Buffer

/-- Which place it is in, counted over all of its `Slots`. -/
@[extern "ele_metal_place_of"] opaque place (b : @& Buffer) : UInt64
@[extern "ele_metal_size"] opaque size (b : @& Buffer) : UInt64
/-- Copy `len` bytes of `src`, starting at `start`, to byte `off`. -/
@[extern "ele_metal_write"] opaque write (b : @& Buffer) (off : UInt64) (src : @& ByteArray) (start len : UInt64) : IO Unit
/-- Write numbers as 32-bit floats, from byte `off`. -/
@[extern "ele_metal_write_floats"] opaque writeFloats (b : @& Buffer) (off : UInt64) (src : @& FloatArray) : IO Unit
@[extern "ele_metal_read"] opaque read (b : @& Buffer) (off len : UInt64) : IO ByteArray
/-- Read `n` 32-bit floats. -/
@[extern "ele_metal_read_floats"] opaque readFloats (b : @& Buffer) (off n : UInt64) : IO FloatArray

end Buffer

/-- 32-bit numbers one after another, as the fields of a kernel's `struct` of `uint`s. -/
def words (ws : List UInt32) : ByteArray :=
  ws.foldl (fun (b : ByteArray) (w : UInt32) => b.push w.toUInt8 |>.push (w >>> 8).toUInt8 |>.push (w >>> 16).toUInt8 |>.push (w >>> 24).toUInt8)
    .empty

end Ele.Metal
