# Structures UDF

The containers AutoIt never shipped - handle-based, generation-checked, tested on x86 and
x64: a record pool, a min-heap, an LRU cache, a skip list, a Bloom filter, a trie, a 2D
KD-tree, HyperLogLog, and **OrderedMap**: one structure that is at the same time a
dictionary, an ordered list, a set, an LRU cache and a deque, in O(1).

    #include "OrderedMap.au3"

    Local $h = _OM_Create(4, True)              ; 4 entries max, LRU order
    _OM_Put($h, "score", 1200)
    _OM_Put($h, "lives", 3)
    Local $v
    If _OM_Get($h, "score", $v) Then ConsoleWrite($v)   ; 1200

## Why this exists

AutoIt gives you two containers, and both hurt:

- **Arrays** are copied whole whenever they are passed or stored, and inserting or
  deleting one element is O(n). A "list" in AutoIt is an array you keep copying.
- **Maps** are fast but unordered, have no eviction, no ordered iteration, no capacity.

And every structure you would build on top (heap, LRU, ordered index) usually ends up as
nested arrays - which AutoIt cannot even chain-index (`$a[$i][$j]` on an array of arrays
fails).

This UDF takes the other road: **records live in a flat pool, the caller manipulates small
integer handles**. No copy, no nested array, O(1) relations, and a handle that can never
resurrect after its record was freed (generation check, no ABA).

## What is inside

| File | Structure | Operations | Self-test |
| --- | --- | --- | --- |
| `Pool.au3` | record pool, generation handles | Alloc / Free / Get / Set / Alive, grows by doubling | T98 |
| `DataStructures.au3` | binary min-heap | Push / Pop / Peek, O(log n) | T98 |
| | LRU cache | Get / Put, O(1), eviction of the least recently used | T98 |
| | skip list (ordered map) | Put / Get / Delete / ordered items, O(log n) expected | T98 |
| | Bloom filter | Add / Has, no false negative | T98 |
| | trie | Put / Get / Delete with pruning / sorted keys | T98 |
| | 2D KD-tree | Insert / nearest / range | T98 |
| | HyperLogLog | Add / Estimate distinct counts | T98 |
| `OrderedMap.au3` | ordered dictionary | Put / Get / Delete / Contains / Keys, ordered, LRU, capacity eviction | T89 |

Every structure is built on the pool: the same handle discipline everywhere.

## OrderedMap: one structure for five needs

| You need | Use |
| --- | --- |
| a dictionary | `_OM_Put` / `_OM_Get` |
| an ordered list | `_OM_Keys` (insertion order, or most recently used first) |
| a set | keys with an empty value |
| an LRU cache | `_OM_Create($capacity, True)` - a read moves the entry to the front |
| a queue / deque | the doubly linked list inside the pool |

All in O(1) average, with capacity eviction and case-sensitive keys.

## Quick start

    #include "Pool.au3"

    _POOL_Init(4, 16)                 ; 4 fields per record, 16 slots
    Local $h = _POOL_Alloc()
    _POOL_Set($h, 0, "hello")
    _POOL_Get($h, 0)                  ; "hello"
    _POOL_Free($h)
    _POOL_Alive($h)                   ; False, forever

    #include "DataStructures.au3"

    Local $hHeap = _DS_HeapCreate()
    _DS_HeapPush($hHeap, 3.5, "low priority")
    _DS_HeapPush($hHeap, 1.0, "high priority")
    _DS_HeapPop($hHeap)               ; "high priority" (smallest priority first)

    Local $hLru = _DS_LruCreate(2)
    _DS_LruPut($hLru, "a", 1)
    _DS_LruPut($hLru, "b", 2)
    Local $v
    _DS_LruGet($hLru, "a", $v)        ; a is now the most recent
    _DS_LruPut($hLru, "c", 3)         ; evicts "b"

    Local $hSkip = _DS_SkipCreate()
    _DS_SkipPut($hSkip, "carol", 30)
    Local $aItems = _DS_SkipItems($hSkip)   ; ordered by key

    Local $hBloom = _DS_BloomCreate(2048, _DS_BloomBestHashes(2048, 200))
    _DS_BloomAdd($hBloom, "seen")
    _DS_BloomHas($hBloom, "seen")     ; 1 (never a false negative)
    _DS_BloomHas($hBloom, "other")    ; 0 or 1 (maybe, a false positive)

    Local $hKd = _DS_KdCreate()
    _DS_KdInsert($hKd, 10.5, 20.0)
    Local $x, $y, $d2
    _DS_KdNearest($hKd, 10.0, 20.0, $x, $y, $d2)
    Local $pts = _DS_KdRange($hKd, 0, 0, 50, 50)

    Local $hHll = _DS_HllCreate(128)
    For $i = 1 To 1000
        _DS_HllAdd($hHll, "user" & $i)
    Next
    _DS_HllEstimate($hHll)            ; about 1000 (standard error ~9% for 128 registers)

## Design principles

- **Flat storage, integer handles**: every relation is one array read, no nested arrays
  (AutoIt cannot chain-index them).
- **Generations**: a freed slot gets a new generation, so an old handle is rejected forever
  - a double free is an error, not a silent corruption.
- **No hidden state per container**: several heaps, caches and maps coexist (the pool is
  shared and initialized on first use).
- **Deterministic internals**: the skiplist heights use an explicit seeded xorshift, not
  `Random()` (whose seed is ignored on AutoIt 3.3.18 - measured).
- **Errors by `@error`**, never a dialog: 1 bad handle, 2 bad argument, 3 API refused.

## When NOT to use it

- Tiny scripts: a plain AutoIt array is simpler for 10 elements.
- Raw throughput on huge data: native arrays with `ByRef` remain faster than any wrapper -
  the pool wins when the structure must be *passed around* or *shrunk*, not in a pure loop.
- If you need multi-threading: AutoIt does not have it (use several processes).

## Requirements

AutoIt 3.3.18 or later. Tested on x86 and x64. No external dependency, no DLL, no GUI.

## Tests

The `tests` folder is self-contained (`_Lib.au3` is the tiny harness):

    cd tests
    AutoIt3.exe T98_Structures.au3     ; every structure, exit 0 = all passed
    AutoIt3.exe T89_OrderedMap.au3     ; OrderedMap against a Map + recency model

Each test checks every function against a reference model (Map, sorted array, brute-force
scan, exact binomial), and both pass on x86 and x64.

## Files

| File | Role |
| --- | --- |
| `Pool.au3` | generation-checked record pool |
| `DataStructures.au3` | heap, LRU, skip list, Bloom, trie, KD-tree, HyperLogLog |
| `OrderedMap.au3` | the ordered dictionary |
| `LICENSE` | MIT |
| `CHANGELOG.md` | versions |

## License

MIT - Copyright (c) 2026 Numeric1. Use it, ship it, sell what you build with it.

## Work with me

Custom containers, AutoIt consulting, debugging, game engines and media tools:
[github.com/Numeric3](https://github.com/Numeric3) - open an issue or send an email.
