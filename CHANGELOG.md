# Changelog

## 1.0.0 - 2026-12-23

First release.

- `Pool.au3`: record pool with generation-checked handles, geometric growth.
- `DataStructures.au3`: binary min-heap, LRU cache, skip list, Bloom filter,
  trie, 2D KD-tree, HyperLogLog - all on the pool.
- `OrderedMap.au3`: ordered dictionary (insertion or access order), capacity
  eviction, O(1) operations - the dictionary, list, set, LRU and deque in one.
- Tests included (`tests`): model-based checks on x86 and x64.
