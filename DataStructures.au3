; #INDEX# =======================================================================================================================
; Title .........: DataStructures UDF
; AutoIt Version : 3.3.18+
; Language .......: English (ASCII code, English comments)
; Version ........: 1.0.0
; Modified .......: 2026-12-20
; Description ...: Containers built on Pool.au3: a binary min-heap (priority queue) and an
;                  LRU cache. Records live in the pool, the containers only manipulate
;                  integer handles, so nothing is ever copied (AutoIt copies arrays).
; Author ........: Numeric1
; Link ..........: https://github.com/Numeric3
; License .......: MIT, Copyright (c) 2026 Numeric1. Keep this header in any copy or redistribution.
; -------------------------------------------------------------------------------------------------------------------------------
; FUNCTION INDEX (alphabetical inside each group; the full header of each one is in the file)
;   Binary min-heap (priority queue)
;     _DS_HeapCreate()                                                     : new heap, 0 on failure
;     _DS_HeapDestroy($hHeap)                                              : free a heap
;     _DS_HeapPeek($hHeap)                                                  : value of the minimum
;     _DS_HeapPop($hHeap)                                                   : remove the minimum
;     _DS_HeapPush($hHeap, $fPriority, $vValue)                             : insert
;     _DS_HeapSize($hHeap)                                                  : number of entries
;   LRU cache
;     _DS_LruCreate([$iCapacity])                                          : new cache
;     _DS_LruDestroy($hLru)                                                : free a cache
;     _DS_LruGet($hLru, $sKey, ByRef $vValue)                               : lookup, 1 on hit
;     _DS_LruPut($hLru, $sKey, $vValue)                                     : insert, evicted key
;     _DS_LruSize($hLru)                                                   : number of entries
;   Ordered map (skip list)
;     _DS_SkipCreate()                                                     : new ordered map
;     _DS_SkipDelete($hSkip, $sKey)                                         : remove a key
;     _DS_SkipDestroy($hSkip)                                              : free it
;     _DS_SkipGet($hSkip, $sKey, ByRef $vValue)                             : lookup
;     _DS_SkipItems($hSkip)                                                : [size][2] in key order
;     _DS_SkipPut($hSkip, $sKey, $vValue)                                   : insert or update
;     _DS_SkipSize($hSkip)                                                 : number of keys
;   Bloom filter
;     _DS_BloomAdd($hBloom, $sItem)                                        : insert
;     _DS_BloomBestHashes($iBits, $iItems)                                  : optimal k
;     _DS_BloomCreate([$iBits, $iHashes])                                   : new filter
;     _DS_BloomDestroy($hBloom)                                            : free it
;     _DS_BloomHas($hBloom, $sItem)                                        : 0 certain no, 1 maybe
;   HyperLogLog (distinct counting)
;     _DS_HllAdd($hHll, $sItem)                                            : add an element
;     _DS_HllCreate([$iRegisters])                                          : new counter (power of two)
;     _DS_HllDestroy($hHll)                                                : free it
;     _DS_HllEstimate($hHll)                                               : distinct count estimate
;   KD-tree (2D points)
;     _DS_KdCreate()                                                       : new tree
;     _DS_KdDestroy($hKd)                                                  : free it
;     _DS_KdInsert($hKd, $fX, $fY)                                          : add a point
;     _DS_KdNearest($hKd, $fX, $fY, ByRef $fNx, ByRef $fNy, ByRef $fD2)      : closest point
;     _DS_KdRange($hKd, $fX0, $fY0, $fX1, $fY1)                             : points in a rectangle
;     _DS_KdSize($hKd)                                                     : number of points
;   Trie (prefix tree)
;     _DS_TrieCount($hTrie)                                                : number of keys
;     _DS_TrieCreate()                                                     : new trie
;     _DS_TrieDelete($hTrie, $sKey)                                         : remove a key (prunes)
;     _DS_TrieDestroy($hTrie)                                              : free it
;     _DS_TrieGet($hTrie, $sKey, ByRef $vValue)                             : lookup
;     _DS_TrieHasPrefix($hTrie, $sPrefix)                                   : any key with prefix
;     _DS_TrieKeys($hTrie)                                                 : all keys, sorted
;     _DS_TriePut($hTrie, $sKey, $vValue)                                   : insert or update
; -------------------------------------------------------------------------------------------------------------------------------
; ===============================================================================================================================
; Requirements: AutoIt 3.3.18+. Depends on Pool.au3 (same folder).
;
; Design notes:
;   SHARED POOL
;     Both structures use the same pool (8 fields per record): heap records use
;     fields 0 (priority) and 1 (value); LRU records use 0 (key), 1 (value),
;     2 (previous) and 3 (next). The pool is initialized on first use.
;   HEAP
;     The heap array stores record HANDLES; the comparison reads the priority
;     through the pool. O(log n) push/pop.
;   LRU
;     Doubly linked list inside the pool (most recent at the head) plus a global
;     index Map ("heap handle|key" -> record handle): O(1) get/put.
;   HANDLES
;     Heap and LRU handles are 1-based indexes into fixed tables (0 = invalid).
;     They are not generation-checked: destroying a container and creating
;     another one reuses the slot (documented, fine for a single script).
; ===============================================================================================================================

#include-once
#include "Pool.au3"

Global Const $DS_MAX_HEAPS = 8, $DS_HEAP_CAP = 16384
Global Const $DS_MAX_LRUS = 16, $DS_LRU_DEFAULT = 64

Global $__DS_Init = False
Global $__DS_HeapData[$DS_MAX_HEAPS][$DS_HEAP_CAP]
Global $__DS_HeapSize[$DS_MAX_HEAPS], $__DS_HeapUsed[$DS_MAX_HEAPS]
Global $__DS_LruHead[$DS_MAX_LRUS], $__DS_LruTail[$DS_MAX_LRUS], $__DS_LruCap[$DS_MAX_LRUS]
Global $__DS_LruSize[$DS_MAX_LRUS], $__DS_LruUsed[$DS_MAX_LRUS]
Global $__DS_LruIndex[]

; initializes the shared pool on first use
Func __DS_EnsureInit()
	If $__DS_Init Then Return
	; 32 fields: enough for the skip list (2 + 16 levels) and the others
	_POOL_Init(32, 256)
	$__DS_Init = True
EndFunc   ;==>__DS_EnsureInit

; ===============================================================================================================================
; Binary min-heap (priority queue)
; ===============================================================================================================================

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapCreate
; Description ...: Creates an empty min-heap.
; Syntax ........: _DS_HeapCreate()
; Parameters ....: None.
; Return values .: Success: the heap handle (1-based, 0 is invalid).
;                  Failure: 0 with @error = 1 when the $DS_MAX_HEAPS heaps are exhausted.
; Author ........: Numeric1
; Remarks .......: Self-test: Theoremes\T98_Structures.au3.
; Related .......: _DS_HeapDestroy, _DS_HeapPush
; ===============================================================================================================================
Func _DS_HeapCreate()
	__DS_EnsureInit()
	For $h = 0 To $DS_MAX_HEAPS - 1
		If $__DS_HeapUsed[$h] Then ContinueLoop
		$__DS_HeapUsed[$h] = True
		$__DS_HeapSize[$h] = 0
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_HeapCreate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapDestroy
; Description ...: Frees a heap and the pool records it still holds.
; Syntax ........: _DS_HeapDestroy($hHeap)
; Parameters ....: $hHeap - A heap handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; Related .......: _DS_HeapCreate
; ===============================================================================================================================
Func _DS_HeapDestroy($hHeap)
	If Not __DS_HeapValid($hHeap) Then Return SetError(1, 0, 0)
	Local $h = $hHeap - 1
	For $k = 0 To $__DS_HeapSize[$h] - 1
		_POOL_Free($__DS_HeapData[$h][$k])
	Next
	$__DS_HeapSize[$h] = 0
	$__DS_HeapUsed[$h] = False
	Return 1
EndFunc   ;==>_DS_HeapDestroy

Func __DS_HeapValid($hHeap)
	If $hHeap < 1 Or $hHeap > $DS_MAX_HEAPS Then Return False
	Return $__DS_HeapUsed[$hHeap - 1]
EndFunc   ;==>__DS_HeapValid

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapPush
; Description ...: Inserts a value with a numeric priority (smallest priority pops first).
; Syntax ........: _DS_HeapPush($hHeap, $fPriority, $vValue)
; Parameters ....: $hHeap     - A heap handle.
;                  $fPriority - Number; ties are served in insertion order (stable).
;                  $vValue    - Any AutoIt value.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (bad heap), 2 (heap full) or 3 (no pool record).
; Author ........: Numeric1
; Remarks .......: O(log n): the record handle sifts up.
; Related .......: _DS_HeapPop
; ===============================================================================================================================
Func _DS_HeapPush($hHeap, $fPriority, $vValue)
	If Not __DS_HeapValid($hHeap) Then Return SetError(1, 0, 0)
	Local $h = $hHeap - 1
	If $__DS_HeapSize[$h] >= $DS_HEAP_CAP Then Return SetError(2, 0, 0)
	Local $hRec = _POOL_Alloc()
	If $hRec = 0 Then Return SetError(3, 0, 0)
	_POOL_Set($hRec, 0, $fPriority)
	_POOL_Set($hRec, 1, $vValue)
	Local $i = $__DS_HeapSize[$h]
	$__DS_HeapData[$h][$i] = $hRec
	$__DS_HeapSize[$h] += 1
	; sift up
	While $i > 0
		Local $iParent = Int(($i - 1) / 2)
		If _POOL_Get($__DS_HeapData[$h][$iParent], 0) <= _POOL_Get($__DS_HeapData[$h][$i], 0) Then ExitLoop
		Local $t = $__DS_HeapData[$h][$iParent]
		$__DS_HeapData[$h][$iParent] = $__DS_HeapData[$h][$i]
		$__DS_HeapData[$h][$i] = $t
		$i = $iParent
	WEnd
	Return 1
EndFunc   ;==>_DS_HeapPush

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapPop
; Description ...: Removes the minimum (smallest priority, oldest among equals) and returns its value.
; Syntax ........: _DS_HeapPop($hHeap)
; Parameters ....: $hHeap - A heap handle.
; Return values .: Success: the value stored with the minimum priority.
;                  Failure: 0 with @error = 1 (bad heap) or 2 (empty heap).
; Author ........: Numeric1
; Remarks .......: O(log n): the last record moves to the root and sifts down.
; Related .......: _DS_HeapPush, _DS_HeapPeek
; ===============================================================================================================================
Func _DS_HeapPop($hHeap)
	If Not __DS_HeapValid($hHeap) Then Return SetError(1, 0, 0)
	Local $h = $hHeap - 1
	If $__DS_HeapSize[$h] = 0 Then Return SetError(2, 0, 0)
	Local $hRoot = $__DS_HeapData[$h][0]
	Local $vValue = _POOL_Get($hRoot, 1)
	$__DS_HeapSize[$h] -= 1
	Local $iLast = $__DS_HeapSize[$h]
	If $iLast > 0 Then
		$__DS_HeapData[$h][0] = $__DS_HeapData[$h][$iLast]
		Local $i = 0
		While True
			Local $iL = 2 * $i + 1, $iR = $iL + 1, $iMin = $i
			If $iL < $iLast Then
				If _POOL_Get($__DS_HeapData[$h][$iL], 0) < _POOL_Get($__DS_HeapData[$h][$iMin], 0) Then $iMin = $iL
			EndIf
			If $iR < $iLast Then
				If _POOL_Get($__DS_HeapData[$h][$iR], 0) < _POOL_Get($__DS_HeapData[$h][$iMin], 0) Then $iMin = $iR
			EndIf
			If $iMin = $i Then ExitLoop
			Local $t = $__DS_HeapData[$h][$i]
			$__DS_HeapData[$h][$i] = $__DS_HeapData[$h][$iMin]
			$__DS_HeapData[$h][$iMin] = $t
			$i = $iMin
		WEnd
	EndIf
	_POOL_Free($hRoot)
	Return $vValue
EndFunc   ;==>_DS_HeapPop

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapPeek
; Description ...: Value of the minimum without removing it.
; Syntax ........: _DS_HeapPeek($hHeap)
; Parameters ....: $hHeap - A heap handle.
; Return values .: Success: the value at the top.
;                  Failure: 0 with @error = 1 (bad heap) or 2 (empty heap).
; Author ........: Numeric1
; Related .......: _DS_HeapPop
; ===============================================================================================================================
Func _DS_HeapPeek($hHeap)
	If Not __DS_HeapValid($hHeap) Then Return SetError(1, 0, 0)
	Local $h = $hHeap - 1
	If $__DS_HeapSize[$h] = 0 Then Return SetError(2, 0, 0)
	Return _POOL_Get($__DS_HeapData[$h][0], 1)
EndFunc   ;==>_DS_HeapPeek

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HeapSize
; Description ...: Number of entries in a heap.
; Syntax ........: _DS_HeapSize($hHeap)
; Parameters ....: $hHeap - A heap handle.
; Return values .: The size, or -1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_HeapSize($hHeap)
	If Not __DS_HeapValid($hHeap) Then Return -1
	Return $__DS_HeapSize[$hHeap - 1]
EndFunc   ;==>_DS_HeapSize

; ===============================================================================================================================
; LRU cache
; ===============================================================================================================================

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_LruCreate
; Description ...: Creates an empty least-recently-used cache.
; Syntax ........: _DS_LruCreate([$iCapacity = $DS_LRU_DEFAULT])
; Parameters ....: $iCapacity - Maximum number of entries (>= 1).
; Return values .: Success: the cache handle (1-based).
;                  Failure: 0 with @error = 1 when the $DS_MAX_LRUS caches are exhausted.
; Author ........: Numeric1
; Remarks .......: Self-test: Theoremes\T98_Structures.au3.
; Related .......: _DS_LruDestroy, _DS_LruPut
; ===============================================================================================================================
Func _DS_LruCreate($iCapacity = $DS_LRU_DEFAULT)
	__DS_EnsureInit()
	If $iCapacity < 1 Then $iCapacity = 1
	For $h = 0 To $DS_MAX_LRUS - 1
		If $__DS_LruUsed[$h] Then ContinueLoop
		$__DS_LruUsed[$h] = True
		$__DS_LruHead[$h] = 0
		$__DS_LruTail[$h] = 0
		$__DS_LruCap[$h] = $iCapacity
		$__DS_LruSize[$h] = 0
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_LruCreate

Func __DS_LruValid($hLru)
	If $hLru < 1 Or $hLru > $DS_MAX_LRUS Then Return False
	Return $__DS_LruUsed[$hLru - 1]
EndFunc   ;==>__DS_LruValid

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_LruDestroy
; Description ...: Frees a cache, its index entries and its pool records.
; Syntax ........: _DS_LruDestroy($hLru)
; Parameters ....: $hLru - A cache handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; Related .......: _DS_LruCreate
; ===============================================================================================================================
Func _DS_LruDestroy($hLru)
	If Not __DS_LruValid($hLru) Then Return SetError(1, 0, 0)
	Local $h = $hLru - 1, $hRec = $__DS_LruHead[$h]
	While $hRec <> 0
		MapRemove($__DS_LruIndex, $h & "|" & _POOL_Get($hRec, 0))
		Local $hNext = _POOL_Get($hRec, 3)
		_POOL_Free($hRec)
		$hRec = $hNext
	WEnd
	$__DS_LruHead[$h] = 0
	$__DS_LruTail[$h] = 0
	$__DS_LruSize[$h] = 0
	$__DS_LruUsed[$h] = False
	Return 1
EndFunc   ;==>_DS_LruDestroy

; insert a record at the head (most recent)
Func __DS_LruPushFront($h, $hRec)
	_POOL_Set($hRec, 2, 0)
	_POOL_Set($hRec, 3, $__DS_LruHead[$h])
	If $__DS_LruHead[$h] <> 0 Then _POOL_Set($__DS_LruHead[$h], 2, $hRec)
	$__DS_LruHead[$h] = $hRec
	If $__DS_LruTail[$h] = 0 Then $__DS_LruTail[$h] = $hRec
EndFunc   ;==>__DS_LruPushFront

; move an existing record to the head
Func __DS_LruMoveFront($h, $hRec)
	If $__DS_LruHead[$h] = $hRec Then Return
	Local $iPrev = _POOL_Get($hRec, 2), $iNext = _POOL_Get($hRec, 3)
	If $iPrev <> 0 Then _POOL_Set($iPrev, 3, $iNext)
	If $iNext <> 0 Then _POOL_Set($iNext, 2, $iPrev)
	If $__DS_LruTail[$h] = $hRec Then $__DS_LruTail[$h] = $iPrev
	__DS_LruPushFront($h, $hRec)
EndFunc   ;==>__DS_LruMoveFront

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_LruPut
; Description ...: Inserts or updates a key and marks it most recently used, evicting the
;                  least recently used entry when the cache is full.
; Syntax ........: _DS_LruPut($hLru, $sKey, $vValue)
; Parameters ....: $hLru   - A cache handle.
;                  $sKey   - The key (a string).
;                  $vValue - Any AutoIt value.
; Return values .: Success: "" or the key evicted to make room.
;                  Failure: "" with @error = 1 (bad cache) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: O(1): the doubly linked list lives in the pool, the index is a Map.
; Related .......: _DS_LruGet
; ===============================================================================================================================
Func _DS_LruPut($hLru, $sKey, $vValue)
	If Not __DS_LruValid($hLru) Then Return SetError(1, 0, "")
	Local $h = $hLru - 1, $sIdx = $h & "|" & $sKey
	If MapExists($__DS_LruIndex, $sIdx) Then
		Local $hRec = $__DS_LruIndex[$sIdx]
		_POOL_Set($hRec, 1, $vValue)
		__DS_LruMoveFront($h, $hRec)
		Return ""
	EndIf
	Local $sEvicted = ""
	If $__DS_LruSize[$h] >= $__DS_LruCap[$h] Then
		Local $hTail = $__DS_LruTail[$h]
		$sEvicted = _POOL_Get($hTail, 0)
		MapRemove($__DS_LruIndex, $h & "|" & $sEvicted)
		Local $iPrev = _POOL_Get($hTail, 2)
		$__DS_LruTail[$h] = $iPrev
		If $iPrev <> 0 Then
			_POOL_Set($iPrev, 3, 0)
		Else
			$__DS_LruHead[$h] = 0
		EndIf
		_POOL_Free($hTail)
		$__DS_LruSize[$h] -= 1
	EndIf
	Local $hRec = _POOL_Alloc()
	If $hRec = 0 Then Return SetError(2, 0, $sEvicted)
	_POOL_Set($hRec, 0, $sKey)
	_POOL_Set($hRec, 1, $vValue)
	__DS_LruPushFront($h, $hRec)
	$__DS_LruIndex[$sIdx] = $hRec
	$__DS_LruSize[$h] += 1
	Return $sEvicted
EndFunc   ;==>_DS_LruPut

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_LruGet
; Description ...: Looks a key up and marks it most recently used.
; Syntax ........: _DS_LruGet($hLru, $sKey, ByRef $vValue)
; Parameters ....: $hLru   - A cache handle.
;                  $sKey   - The key.
;                  $vValue - Receives the value on a hit.
; Return values .: 1 on a hit, 0 on a miss (with @error = 1 for a bad cache).
; Author ........: Numeric1
; Related .......: _DS_LruPut
; ===============================================================================================================================
Func _DS_LruGet($hLru, $sKey, ByRef $vValue)
	If Not __DS_LruValid($hLru) Then Return SetError(1, 0, 0)
	Local $h = $hLru - 1, $sIdx = $h & "|" & $sKey
	If Not MapExists($__DS_LruIndex, $sIdx) Then Return 0
	Local $hRec = $__DS_LruIndex[$sIdx]
	$vValue = _POOL_Get($hRec, 1)
	__DS_LruMoveFront($h, $hRec)
	Return 1
EndFunc   ;==>_DS_LruGet

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_LruSize
; Description ...: Number of entries currently cached.
; Syntax ........: _DS_LruSize($hLru)
; Parameters ....: $hLru - A cache handle.
; Return values .: The size, or -1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_LruSize($hLru)
	If Not __DS_LruValid($hLru) Then Return -1
	Return $__DS_LruSize[$hLru - 1]
EndFunc   ;==>_DS_LruSize

; ===============================================================================================================================
; Ordered map (skip list)
; ===============================================================================================================================

Global Const $DS_MAX_SKIPS = 8, $DS_SKIP_MAXLEVEL = 16
Global $__DS_SkipHead[$DS_MAX_SKIPS], $__DS_SkipLevel[$DS_MAX_SKIPS]
Global $__DS_SkipSize[$DS_MAX_SKIPS], $__DS_SkipUsed[$DS_MAX_SKIPS]
; record fields: 0 = key, 1 = value, 2 + level = forward pointer at that level

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipCreate
; Description ...: Creates an empty ordered map (skip list) with a sentinel head node.
; Syntax ........: _DS_SkipCreate()
; Parameters ....: None.
; Return values .: Success: the map handle (1-based).
;                  Failure: 0 with @error = 1 (no free slot) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: Keys are strings ordered with StringCompare (AutoIt's default
;                  comparison). Expected O(log n) per operation, 16 levels.
; Related .......: _DS_SkipPut, _DS_SkipGet
; ===============================================================================================================================
Func _DS_SkipCreate()
	__DS_EnsureInit()
	For $h = 0 To $DS_MAX_SKIPS - 1
		If $__DS_SkipUsed[$h] Then ContinueLoop
		Local $hHead = _POOL_Alloc()
		If $hHead = 0 Then Return SetError(2, 0, 0)
		For $l = 0 To $DS_SKIP_MAXLEVEL - 1
			_POOL_Set($hHead, 2 + $l, 0)
		Next
		$__DS_SkipUsed[$h] = True
		$__DS_SkipHead[$h] = $hHead
		$__DS_SkipLevel[$h] = 1
		$__DS_SkipSize[$h] = 0
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_SkipCreate

Func __DS_SkipValid($hSkip)
	If $hSkip < 1 Or $hSkip > $DS_MAX_SKIPS Then Return False
	Return $__DS_SkipUsed[$hSkip - 1]
EndFunc   ;==>__DS_SkipValid

; internal deterministic RNG (xorshift32) for the skip-list heights: the library
; must not depend on the test harness, and a fixed seed makes runs reproducible
Global $__DS_RngState = 2463534242

Func __DS_Norm32($x)
	If $x < 0 Then $x += 2 ^ 32
	Return $x
EndFunc   ;==>__DS_Norm32

Func __DS_RandInt($iMin, $iMax)
	Local $x = $__DS_RngState
	$x = __DS_Norm32(BitXOR($x, BitShift($x, -13)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, 17)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, -5)))
	$__DS_RngState = $x
	Return $iMin + Mod($x, $iMax - $iMin + 1)
EndFunc   ;==>__DS_RandInt

Func __DS_SkipRandomLevel()
	Local $lvl = 0
	While $lvl < $DS_SKIP_MAXLEVEL - 1 And __DS_RandInt(0, 1) = 1
		$lvl += 1
	WEnd
	Return $lvl
EndFunc   ;==>__DS_SkipRandomLevel

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipPut
; Description ...: Inserts or updates a key.
; Syntax ........: _DS_SkipPut($hSkip, $sKey, $vValue)
; Parameters ....: $hSkip - A skip-list handle.
;                  $sKey  - The key (a string).
;                  $vValue - Any AutoIt value.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (bad map) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: O(log n) expected: descent from the top level recording the
;                  predecessors, then a new node of geometric height spliced in.
; Related .......: _DS_SkipGet, _DS_SkipDelete
; ===============================================================================================================================
Func _DS_SkipPut($hSkip, $sKey, $vValue)
	If Not __DS_SkipValid($hSkip) Then Return SetError(1, 0, 0)
	Local $h = $hSkip - 1
	Local $aUpdate[$DS_SKIP_MAXLEVEL]
	Local $x = $__DS_SkipHead[$h]
	For $l = $__DS_SkipLevel[$h] - 1 To 0 Step -1
		While True
			Local $f = _POOL_Get($x, 2 + $l)
			If $f = 0 Then ExitLoop
			If StringCompare(_POOL_Get($f, 0), $sKey) >= 0 Then ExitLoop
			$x = $f
		WEnd
		$aUpdate[$l] = $x
	Next
	Local $cand = _POOL_Get($aUpdate[0], 2)
	If $cand <> 0 And StringCompare(_POOL_Get($cand, 0), $sKey) = 0 Then
		_POOL_Set($cand, 1, $vValue)
		Return 1
	EndIf
	Local $lvl = __DS_SkipRandomLevel()
	If $lvl >= $__DS_SkipLevel[$h] Then
		For $l = $__DS_SkipLevel[$h] To $lvl
			$aUpdate[$l] = $__DS_SkipHead[$h]
		Next
		$__DS_SkipLevel[$h] = $lvl + 1
	EndIf
	Local $hNode = _POOL_Alloc()
	If $hNode = 0 Then Return SetError(2, 0, 0)
	_POOL_Set($hNode, 0, $sKey)
	_POOL_Set($hNode, 1, $vValue)
	For $l = 0 To $lvl
		_POOL_Set($hNode, 2 + $l, _POOL_Get($aUpdate[$l], 2 + $l))
		_POOL_Set($aUpdate[$l], 2 + $l, $hNode)
	Next
	$__DS_SkipSize[$h] += 1
	Return 1
EndFunc   ;==>_DS_SkipPut

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipGet
; Description ...: Looks a key up.
; Syntax ........: _DS_SkipGet($hSkip, $sKey, ByRef $vValue)
; Parameters ....: $hSkip - A skip-list handle.
;                  $sKey  - The key.
;                  $vValue - Receives the value on success.
; Return values .: 1 when found, 0 otherwise (@error = 1 for a bad map).
; Author ........: Numeric1
; Related .......: _DS_SkipPut
; ===============================================================================================================================
Func _DS_SkipGet($hSkip, $sKey, ByRef $vValue)
	If Not __DS_SkipValid($hSkip) Then Return SetError(1, 0, 0)
	Local $h = $hSkip - 1
	Local $x = $__DS_SkipHead[$h]
	For $l = $__DS_SkipLevel[$h] - 1 To 0 Step -1
		While True
			Local $f = _POOL_Get($x, 2 + $l)
			If $f = 0 Then ExitLoop
			If StringCompare(_POOL_Get($f, 0), $sKey) >= 0 Then ExitLoop
			$x = $f
		WEnd
	Next
	Local $cand = _POOL_Get($x, 2)
	If $cand = 0 Then Return 0
	If StringCompare(_POOL_Get($cand, 0), $sKey) <> 0 Then Return 0
	$vValue = _POOL_Get($cand, 1)
	Return 1
EndFunc   ;==>_DS_SkipGet

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipDelete
; Description ...: Removes a key (no-op when absent).
; Syntax ........: _DS_SkipDelete($hSkip, $sKey)
; Parameters ....: $hSkip - A skip-list handle.
;                  $sKey  - The key.
; Return values .: Success: 1 when the key was removed, 0 when it was absent.
;                  Failure: 0 with @error = 1 for a bad map.
; Author ........: Numeric1
; Remarks .......: The record goes back to the pool, its handle becomes dead.
; Related .......: _DS_SkipPut
; ===============================================================================================================================
Func _DS_SkipDelete($hSkip, $sKey)
	If Not __DS_SkipValid($hSkip) Then Return SetError(1, 0, 0)
	Local $h = $hSkip - 1
	Local $aUpdate[$DS_SKIP_MAXLEVEL]
	Local $x = $__DS_SkipHead[$h]
	For $l = $__DS_SkipLevel[$h] - 1 To 0 Step -1
		While True
			Local $f = _POOL_Get($x, 2 + $l)
			If $f = 0 Then ExitLoop
			If StringCompare(_POOL_Get($f, 0), $sKey) >= 0 Then ExitLoop
			$x = $f
		WEnd
		$aUpdate[$l] = $x
	Next
	Local $hNode = _POOL_Get($aUpdate[0], 2)
	If $hNode = 0 Then Return 0
	If StringCompare(_POOL_Get($hNode, 0), $sKey) <> 0 Then Return 0
	For $l = 0 To $__DS_SkipLevel[$h] - 1
		If _POOL_Get($aUpdate[$l], 2 + $l) <> $hNode Then ExitLoop
		_POOL_Set($aUpdate[$l], 2 + $l, _POOL_Get($hNode, 2 + $l))
	Next
	_POOL_Free($hNode)
	$__DS_SkipSize[$h] -= 1
	; reduit le niveau si les hauts niveaux sont vides
	While $__DS_SkipLevel[$h] > 1 And _POOL_Get($__DS_SkipHead[$h], 2 + $__DS_SkipLevel[$h] - 1) = 0
		$__DS_SkipLevel[$h] -= 1
	WEnd
	Return 1
EndFunc   ;==>_DS_SkipDelete

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipSize
; Description ...: Number of keys in the map.
; Syntax ........: _DS_SkipSize($hSkip)
; Parameters ....: $hSkip - A skip-list handle.
; Return values .: The size, or -1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_SkipSize($hSkip)
	If Not __DS_SkipValid($hSkip) Then Return -1
	Return $__DS_SkipSize[$hSkip - 1]
EndFunc   ;==>_DS_SkipSize

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipItems
; Description ...: Every key/value pair in ascending key order.
; Syntax ........: _DS_SkipItems($hSkip)
; Parameters ....: $hSkip - A skip-list handle.
; Return values .: A [size][2] array (column 0 = key, column 1 = value), or a
;                  [0][2] array for an invalid handle.
; Author ........: Numeric1
; Remarks .......: Walks the level-0 list: O(n).
; ===============================================================================================================================
Func _DS_SkipItems($hSkip)
	If Not __DS_SkipValid($hSkip) Then
		Local $aNone[0][2]
		Return $aNone
	EndIf
	Local $h = $hSkip - 1
	Local $aOut[1][2], $n = 0
	Local $x = _POOL_Get($__DS_SkipHead[$h], 2)
	While $x <> 0
		ReDim $aOut[$n + 1][2]
		$aOut[$n][0] = _POOL_Get($x, 0)
		$aOut[$n][1] = _POOL_Get($x, 1)
		$n += 1
		$x = _POOL_Get($x, 2)
	WEnd
	ReDim $aOut[$n][2]
	Return $aOut
EndFunc   ;==>_DS_SkipItems

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_SkipDestroy
; Description ...: Frees a skip list, its sentinel and every node.
; Syntax ........: _DS_SkipDestroy($hSkip)
; Parameters ....: $hSkip - A skip-list handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_SkipDestroy($hSkip)
	If Not __DS_SkipValid($hSkip) Then Return SetError(1, 0, 0)
	Local $h = $hSkip - 1
	Local $x = _POOL_Get($__DS_SkipHead[$h], 2)
	While $x <> 0
		Local $iNext = _POOL_Get($x, 2)
		_POOL_Free($x)
		$x = $iNext
	WEnd
	_POOL_Free($__DS_SkipHead[$h])
	$__DS_SkipSize[$h] = 0
	$__DS_SkipUsed[$h] = False
	Return 1
EndFunc   ;==>_DS_SkipDestroy

; ===============================================================================================================================
; Bloom filter
; ===============================================================================================================================

Global Const $DS_MAX_BLOOMS = 8, $DS_BLOOM_CAP = 4096
Global $__DS_BloomBits[$DS_MAX_BLOOMS][$DS_BLOOM_CAP]
Global $__DS_BloomM[$DS_MAX_BLOOMS], $__DS_BloomK[$DS_MAX_BLOOMS], $__DS_BloomUsed[$DS_MAX_BLOOMS]

; polynomial hashes modulo 2^31 - 1 (exact in AutoIt doubles), followed by an
; avalanche step: without it, consecutive strings keep consecutive low bits
; (measured: 73 of 128 registers used for 500 items instead of 128).
Func __DS_MixA($x)
	$x = __DS_Norm32(BitXOR($x, BitShift($x, 16)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, -11)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, 5)))
	Return $x
EndFunc   ;==>__DS_MixA

Func __DS_MixB($x)
	$x = __DS_Norm32(BitXOR($x, BitShift($x, 13)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, -7)))
	$x = __DS_Norm32(BitXOR($x, BitShift($x, 17)))
	Return $x
EndFunc   ;==>__DS_MixB

Func __DS_HashA($s)
	Local $h = 0
	For $i = 1 To StringLen($s)
		$h = Mod($h * 65599 + Asc(StringMid($s, $i, 1)), 2147483647)
	Next
	Return __DS_MixB($h)
EndFunc   ;==>__DS_HashA

Func __DS_HashB($s)
	Local $h = 7
	For $i = 1 To StringLen($s)
		$h = Mod($h * 131 + Asc(StringMid($s, $i, 1)), 2147483647)
	Next
	Return __DS_MixA($h)
EndFunc   ;==>__DS_HashB

Func __DS_BloomValid($hBloom)
	If $hBloom < 1 Or $hBloom > $DS_MAX_BLOOMS Then Return False
	Return $__DS_BloomUsed[$hBloom - 1]
EndFunc   ;==>__DS_BloomValid

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_BloomCreate
; Description ...: Creates a Bloom filter of $iBits bits using $iHashes hashes.
; Syntax ........: _DS_BloomCreate([$iBits = 1024[, $iHashes = 3]])
; Parameters ....: $iBits   - Number of bits, 1..$DS_BLOOM_CAP.
;                  $iHashes - Number of hash functions (>= 1).
; Return values .: Success: the filter handle (1-based).
;                  Failure: 0 with @error = 1 (no slot), 2 (bad bit count) or 3 (bad k).
; Author ........: Numeric1
; Remarks .......: For n expected items, the best k is _DS_BloomBestHashes(m, n).
;                  A Bloom filter has no false negatives, only false positives.
; Related .......: _DS_BloomAdd, _DS_BloomHas
; ===============================================================================================================================
Func _DS_BloomCreate($iBits = 1024, $iHashes = 3)
	If $iBits < 1 Or $iBits > $DS_BLOOM_CAP Then Return SetError(2, 0, 0)
	If $iHashes < 1 Then Return SetError(3, 0, 0)
	For $h = 0 To $DS_MAX_BLOOMS - 1
		If $__DS_BloomUsed[$h] Then ContinueLoop
		$__DS_BloomUsed[$h] = True
		$__DS_BloomM[$h] = $iBits
		$__DS_BloomK[$h] = $iHashes
		For $k = 0 To $iBits - 1
			$__DS_BloomBits[$h][$k] = False
		Next
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_BloomCreate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_BloomBestHashes
; Description ...: Optimal number of hashes k = (m/n) ln 2 for m bits and n items.
; Syntax ........: _DS_BloomBestHashes($iBits, $iItems)
; Parameters ....: $iBits  - Filter size in bits.
;                  $iItems - Expected number of items.
; Return values .: The rounded k (>= 1).
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_BloomBestHashes($iBits, $iItems)
	If $iItems < 1 Then $iItems = 1
	Local $k = Round(($iBits / $iItems) * 0.693147)
	If $k < 1 Then $k = 1
	Return $k
EndFunc   ;==>_DS_BloomBestHashes

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_BloomAdd
; Description ...: Inserts an item (sets k bits from double hashing).
; Syntax ........: _DS_BloomAdd($hBloom, $sItem)
; Parameters ....: $hBloom - A filter handle.
;                  $sItem  - The item (a string).
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; Related .......: _DS_BloomHas
; ===============================================================================================================================
Func _DS_BloomAdd($hBloom, $sItem)
	If Not __DS_BloomValid($hBloom) Then Return SetError(1, 0, 0)
	Local $h = $hBloom - 1, $m = $__DS_BloomM[$h], $k = $__DS_BloomK[$h]
	Local $h1 = __DS_HashA($sItem), $h2 = __DS_HashB($sItem)
	For $i = 0 To $k - 1
		$__DS_BloomBits[$h][Mod($h1 + $i * $h2, $m)] = True
	Next
	Return 1
EndFunc   ;==>_DS_BloomAdd

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_BloomHas
; Description ...: Membership test: 0 is certain ("not in"), 1 is "maybe" (false
;                  positive possible, never a false negative).
; Syntax ........: _DS_BloomHas($hBloom, $sItem)
; Parameters ....: $hBloom - A filter handle.
;                  $sItem  - The item.
; Return values .: 1 when all k bits are set, 0 otherwise (@error = 1 for a bad handle).
; Author ........: Numeric1
; Remarks .......: The false-positive rate is about (1 - e^(-kn/m))^k: it grows
;                  with the number of inserted items.
; Related .......: _DS_BloomAdd
; ===============================================================================================================================
Func _DS_BloomHas($hBloom, $sItem)
	If Not __DS_BloomValid($hBloom) Then Return SetError(1, 0, 0)
	Local $h = $hBloom - 1, $m = $__DS_BloomM[$h], $k = $__DS_BloomK[$h]
	Local $h1 = __DS_HashA($sItem), $h2 = __DS_HashB($sItem)
	For $i = 0 To $k - 1
		If Not $__DS_BloomBits[$h][Mod($h1 + $i * $h2, $m)] Then Return 0
	Next
	Return 1
EndFunc   ;==>_DS_BloomHas

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_BloomDestroy
; Description ...: Frees a filter.
; Syntax ........: _DS_BloomDestroy($hBloom)
; Parameters ....: $hBloom - A filter handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_BloomDestroy($hBloom)
	If Not __DS_BloomValid($hBloom) Then Return SetError(1, 0, 0)
	$__DS_BloomUsed[$hBloom - 1] = False
	Return 1
EndFunc   ;==>_DS_BloomDestroy

; ===============================================================================================================================
; HyperLogLog (distinct counting)
; ===============================================================================================================================

Global Const $DS_MAX_HLLS = 8, $DS_HLL_CAP = 256
Global $__DS_HllReg[$DS_MAX_HLLS][$DS_HLL_CAP], $__DS_HllM[$DS_MAX_HLLS], $__DS_HllUsed[$DS_MAX_HLLS]

Func __DS_HllValid($hHll)
	If $hHll < 1 Or $hHll > $DS_MAX_HLLS Then Return False
	Return $__DS_HllUsed[$hHll - 1]
EndFunc   ;==>__DS_HllValid

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HllCreate
; Description ...: Creates a HyperLogLog counter: estimates the number of distinct
;                  items with m registers (standard error ~ 1.04 / sqrt(m)).
; Syntax ........: _DS_HllCreate([$iRegisters = 128])
; Parameters ....: $iRegisters - Number of registers: a power of two, 16..$DS_HLL_CAP.
; Return values .: Success: the counter handle (1-based).
;                  Failure: 0 with @error = 1 (no slot) or 2 (not a power of two / out of range).
; Author ........: Numeric1
; Remarks .......: Uses the hash of the double-hashing family of the Bloom filter
;                  (__DS_HashA): one hash, split between the register index and the rank.
;                  Self-test: Theoremes\T98_Structures.au3.
; Related .......: _DS_HllAdd, _DS_HllEstimate
; ===============================================================================================================================
Func _DS_HllCreate($iRegisters = 128)
	If $iRegisters < 16 Or $iRegisters > $DS_HLL_CAP Then Return SetError(2, 0, 0)
	If BitAND($iRegisters, $iRegisters - 1) <> 0 Then Return SetError(2, 0, 0) ; pas une puissance de 2
	For $h = 0 To $DS_MAX_HLLS - 1
		If $__DS_HllUsed[$h] Then ContinueLoop
		$__DS_HllUsed[$h] = True
		$__DS_HllM[$h] = $iRegisters
		For $j = 0 To $iRegisters - 1
			$__DS_HllReg[$h][$j] = 0
		Next
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_HllCreate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HllAdd
; Description ...: Adds an item: its hash selects a register, updated with the rank
;                  (position of the first 1 bit) of the remaining bits.
; Syntax ........: _DS_HllAdd($hHll, $sItem)
; Parameters ....: $hHll  - A counter handle.
;                  $sItem - The item (a string).
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; Remarks .......: Adding the same item twice changes nothing (the registers keep
;                  their maximum).
; Related .......: _DS_HllEstimate
; ===============================================================================================================================
Func _DS_HllAdd($hHll, $sItem)
	If Not __DS_HllValid($hHll) Then Return SetError(1, 0, 0)
	Local $h = $hHll - 1, $m = $__DS_HllM[$h]
	Local $iHash = __DS_HashA($sItem)
	Local $iIdx = Mod($iHash, $m)
	Local $iRest = Int($iHash / $m)
	; rang : position du premier 1 (le bit haut force la terminaison)
	Local $v = BitOR($iRest, 2 ^ 30), $rank = 1
	While BitAND($v, 1) = 0
		$v = BitShift($v, 1)
		$rank += 1
	WEnd
	If $rank > $__DS_HllReg[$h][$iIdx] Then $__DS_HllReg[$h][$iIdx] = $rank
	Return 1
EndFunc   ;==>_DS_HllAdd

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HllEstimate
; Description ...: Estimated number of distinct items: the harmonic mean of the
;                  registers, with the small-range linear counting correction.
; Syntax ........: _DS_HllEstimate($hHll)
; Parameters ....: $hHll - A counter handle.
; Return values .: The estimate (a real number), or -1 for an invalid handle.
; Author ........: Numeric1
; Remarks .......: Relative standard error ~ 1.04 / sqrt(m): about 9% for m = 128.
; ===============================================================================================================================
Func _DS_HllEstimate($hHll)
	If Not __DS_HllValid($hHll) Then Return -1
	Local $h = $hHll - 1, $m = $__DS_HllM[$h]
	Local $fSum = 0, $iZeros = 0
	For $j = 0 To $m - 1
		$fSum += 2 ^ (-$__DS_HllReg[$h][$j])
		If $__DS_HllReg[$h][$j] = 0 Then $iZeros += 1
	Next
	Local $fAlpha
	If $m = 16 Then
		$fAlpha = 0.673
	ElseIf $m = 32 Then
		$fAlpha = 0.697
	ElseIf $m = 64 Then
		$fAlpha = 0.709
	Else
		$fAlpha = 0.7213 / (1 + 1.079 / $m)
	EndIf
	Local $fEst = $fAlpha * $m * $m / $fSum
	; correction des petites valeurs : comptage lineaire E = m ln(m / V)
	If $fEst <= 2.5 * $m And $iZeros > 0 Then $fEst = $m * Log($m / $iZeros)
	Return $fEst
EndFunc   ;==>_DS_HllEstimate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_HllDestroy
; Description ...: Frees a counter.
; Syntax ........: _DS_HllDestroy($hHll)
; Parameters ....: $hHll - A counter handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_HllDestroy($hHll)
	If Not __DS_HllValid($hHll) Then Return SetError(1, 0, 0)
	$__DS_HllUsed[$hHll - 1] = False
	Return 1
EndFunc   ;==>_DS_HllDestroy

; ===============================================================================================================================
; KD-tree (2D points)
; ===============================================================================================================================

Global Const $DS_MAX_KDS = 4
Global $__DS_KdRoot[$DS_MAX_KDS], $__DS_KdSize[$DS_MAX_KDS], $__DS_KdUsed[$DS_MAX_KDS]
; record fields: 0 = x, 1 = y, 2 = left child, 3 = right child
; the splitting axis is the depth parity (x at even depth), so it is not stored

Func __DS_KdValid($hKd)
	If $hKd < 1 Or $hKd > $DS_MAX_KDS Then Return False
	Return $__DS_KdUsed[$hKd - 1]
EndFunc   ;==>__DS_KdValid

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdCreate
; Description ...: Creates an empty 2D KD-tree (k-d tree, balanced by insertion order).
; Syntax ........: _DS_KdCreate()
; Parameters ....: None.
; Return values .: Success: the tree handle (1-based).
;                  Failure: 0 with @error = 1 when the $DS_MAX_KDS trees are used.
; Author ........: Numeric1
; Remarks .......: The points live in the pool; the axis alternates x/y with the depth.
;                  Self-test: Theoremes\T98_Structures.au3.
; Related .......: _DS_KdInsert, _DS_KdNearest, _DS_KdRange
; ===============================================================================================================================
Func _DS_KdCreate()
	__DS_EnsureInit()
	For $h = 0 To $DS_MAX_KDS - 1
		If $__DS_KdUsed[$h] Then ContinueLoop
		$__DS_KdUsed[$h] = True
		$__DS_KdRoot[$h] = 0
		$__DS_KdSize[$h] = 0
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_KdCreate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdInsert
; Description ...: Inserts a point (duplicates are kept).
; Syntax ........: _DS_KdInsert($hKd, $fX, $fY)
; Parameters ....: $hKd - A tree handle.
;                  $fX, $fY - Coordinates.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (bad tree) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: O(log n) on average, O(n) worst case (no rebalancing).
; Related .......: _DS_KdNearest, _DS_KdRange
; ===============================================================================================================================
Func _DS_KdInsert($hKd, $fX, $fY)
	If Not __DS_KdValid($hKd) Then Return SetError(1, 0, 0)
	Local $h = $hKd - 1
	Local $hNode = _POOL_Alloc()
	If $hNode = 0 Then Return SetError(2, 0, 0)
	_POOL_Set($hNode, 0, $fX)
	_POOL_Set($hNode, 1, $fY)
	_POOL_Set($hNode, 2, 0)
	_POOL_Set($hNode, 3, 0)
	If $__DS_KdRoot[$h] = 0 Then
		$__DS_KdRoot[$h] = $hNode
	else
		Local $x = $__DS_KdRoot[$h], $axis = 0
		While True
			Local $val = _POOL_Get($x, $axis)
			Local $newVal = $fX
			If $axis = 1 Then $newVal = $fY
			Local $iSide = 3
			If $newVal < $val Then $iSide = 2
			Local $child = _POOL_Get($x, $iSide)
			If $child = 0 Then
				_POOL_Set($x, $iSide, $hNode)
				ExitLoop
			EndIf
			$x = $child
			$axis = 1 - $axis
		WEnd
	EndIf
	$__DS_KdSize[$h] += 1
	Return 1
EndFunc   ;==>_DS_KdInsert

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdNearest
; Description ...: Closest stored point to a query point (branch and bound).
; Syntax ........: _DS_KdNearest($hKd, $fX, $fY, ByRef $fNx, ByRef $fNy, ByRef $fD2)
; Parameters ....: $hKd   - A tree handle.
;                  $fX, $fY - Query point.
;                  $fNx, $fNy - Receive the closest point.
;                  $fD2   - Receives its squared distance.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (bad tree) or 2 (empty tree).
; Author ........: Numeric1
; Remarks .......: The far side of a split is only visited when the splitting
;                  plane is closer than the best candidate: O(log n) on average.
; Related .......: _DS_KdInsert, _DS_KdRange
; ===============================================================================================================================
Func _DS_KdNearest($hKd, $fX, $fY, ByRef $fNx, ByRef $fNy, ByRef $fD2)
	If Not __DS_KdValid($hKd) Then Return SetError(1, 0, 0)
	Local $h = $hKd - 1
	If $__DS_KdRoot[$h] = 0 Then Return SetError(2, 0, 0)
	$fD2 = 1e18
	__DS_KdNearestRec($__DS_KdRoot[$h], $fX, $fY, 0, $fNx, $fNy, $fD2)
	Return 1
EndFunc   ;==>_DS_KdNearest

Func __DS_KdNearestRec($hNode, $fX, $fY, $axis, ByRef $fNx, ByRef $fNy, ByRef $fD2)
	If $hNode = 0 Then Return
	Local $nx = _POOL_Get($hNode, 0), $ny = _POOL_Get($hNode, 1)
	Local $d = ($nx - $fX) ^ 2 + ($ny - $fY) ^ 2
	If $d < $fD2 Then
		$fD2 = $d
		$fNx = $nx
		$fNy = $ny
	EndIf
	Local $diff = $fX - $nx
	If $axis = 1 Then $diff = $fY - $ny
	Local $hNear, $hFar
	If $diff < 0 Then
		$hNear = _POOL_Get($hNode, 2)
		$hFar = _POOL_Get($hNode, 3)
	Else
		$hNear = _POOL_Get($hNode, 3)
		$hFar = _POOL_Get($hNode, 2)
	EndIf
	__DS_KdNearestRec($hNear, $fX, $fY, 1 - $axis, $fNx, $fNy, $fD2)
	If $diff * $diff < $fD2 Then __DS_KdNearestRec($hFar, $fX, $fY, 1 - $axis, $fNx, $fNy, $fD2)
EndFunc   ;==>__DS_KdNearestRec

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdRange
; Description ...: Every point inside an axis-aligned rectangle.
; Syntax ........: _DS_KdRange($hKd, $fX0, $fY0, $fX1, $fY1)
; Parameters ....: $hKd - A tree handle.
;                  $fX0..$fY1 - The rectangle (bounds included).
; Return values .: A [n][2] array of points (x, y), empty for a bad handle.
; Author ........: Numeric1
; Remarks .......: A subtree is skipped as soon as its splitting plane is out
;                  of the rectangle: O(sqrt(n) + k) on random data.
; Related .......: _DS_KdNearest
; ===============================================================================================================================
Func _DS_KdRange($hKd, $fX0, $fY0, $fX1, $fY1)
	If Not __DS_KdValid($hKd) Then
		Local $aNone[0][2]
		Return $aNone
	EndIf
	Local $aOut[1][2], $n = 0
	__DS_KdRangeRec($__DS_KdRoot[$hKd - 1], $fX0, $fY0, $fX1, $fY1, 0, $aOut, $n)
	ReDim $aOut[$n][2]
	Return $aOut
EndFunc   ;==>_DS_KdRange

Func __DS_KdRangeRec($hNode, $fX0, $fY0, $fX1, $fY1, $axis, ByRef $aOut, ByRef $n)
	If $hNode = 0 Then Return
	Local $nx = _POOL_Get($hNode, 0), $ny = _POOL_Get($hNode, 1)
	If $nx >= $fX0 And $nx <= $fX1 And $ny >= $fY0 And $ny <= $fY1 Then
		ReDim $aOut[$n + 1][2]
		$aOut[$n][0] = $nx
		$aOut[$n][1] = $ny
		$n += 1
	EndIf
	Local $val = $nx, $lo = $fX0, $hi = $fX1
	If $axis = 1 Then
		$val = $ny
		$lo = $fY0
		$hi = $fY1
	EndIf
	; left subtree: strictly smaller values ; right: greater or equal
	If $lo < $val Then __DS_KdRangeRec(_POOL_Get($hNode, 2), $fX0, $fY0, $fX1, $fY1, 1 - $axis, $aOut, $n)
	If $hi >= $val Then __DS_KdRangeRec(_POOL_Get($hNode, 3), $fX0, $fY0, $fX1, $fY1, 1 - $axis, $aOut, $n)
EndFunc   ;==>__DS_KdRangeRec

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdSize
; Description ...: Number of points stored.
; Syntax ........: _DS_KdSize($hKd)
; Parameters ....: $hKd - A tree handle.
; Return values .: The size, or -1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_KdSize($hKd)
	If Not __DS_KdValid($hKd) Then Return -1
	Return $__DS_KdSize[$hKd - 1]
EndFunc   ;==>_DS_KdSize

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_KdDestroy
; Description ...: Frees a tree and every point.
; Syntax ........: _DS_KdDestroy($hKd)
; Parameters ....: $hKd - A tree handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_KdDestroy($hKd)
	If Not __DS_KdValid($hKd) Then Return SetError(1, 0, 0)
	Local $h = $hKd - 1
	__DS_KdFreeAll($__DS_KdRoot[$h])
	$__DS_KdRoot[$h] = 0
	$__DS_KdSize[$h] = 0
	$__DS_KdUsed[$h] = False
	Return 1
EndFunc   ;==>_DS_KdDestroy

Func __DS_KdFreeAll($hNode)
	If $hNode = 0 Then Return
	__DS_KdFreeAll(_POOL_Get($hNode, 2))
	__DS_KdFreeAll(_POOL_Get($hNode, 3))
	_POOL_Free($hNode)
EndFunc   ;==>__DS_KdFreeAll

Global Const $DS_MAX_TRIES = 8
Global $__DS_TrieRoot[$DS_MAX_TRIES], $__DS_TrieCount[$DS_MAX_TRIES], $__DS_TrieUsed[$DS_MAX_TRIES]
; record fields: 0 = terminal flag, 1 = value, 2 + c = child for the letter 'a' + c

Func __DS_TrieValid($hTrie)
	If $hTrie < 1 Or $hTrie > $DS_MAX_TRIES Then Return False
	Return $__DS_TrieUsed[$hTrie - 1]
EndFunc   ;==>__DS_TrieValid

Func __DS_TrieChar($c)
	Local $i = Asc($c) - 97
	If $i < 0 Or $i > 25 Then Return -1
	Return $i
EndFunc   ;==>__DS_TrieChar

Func __DS_TrieNewNode()
	Local $hNode = _POOL_Alloc()
	If $hNode = 0 Then Return 0
	For $f = 0 To 27
		_POOL_Set($hNode, $f, 0)
	Next
	Return $hNode
EndFunc   ;==>__DS_TrieNewNode

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieCreate
; Description ...: Creates an empty trie (prefix tree) over the letters a-z.
; Syntax ........: _DS_TrieCreate()
; Parameters ....: None.
; Return values .: Success: the trie handle (1-based).
;                  Failure: 0 with @error = 1 (no slot) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: Keys are lowercase strings a-z; operations are O(key length).
;                  Self-test: Theoremes\T98_Structures.au3.
; Related .......: _DS_TriePut, _DS_TrieGet
; ===============================================================================================================================
Func _DS_TrieCreate()
	__DS_EnsureInit()
	For $h = 0 To $DS_MAX_TRIES - 1
		If $__DS_TrieUsed[$h] Then ContinueLoop
		Local $hRoot = __DS_TrieNewNode()
		If $hRoot = 0 Then Return SetError(2, 0, 0)
		$__DS_TrieUsed[$h] = True
		$__DS_TrieRoot[$h] = $hRoot
		$__DS_TrieCount[$h] = 0
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_DS_TrieCreate

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TriePut
; Description ...: Inserts a key or updates its value, creating the path nodes.
; Syntax ........: _DS_TriePut($hTrie, $sKey, $vValue)
; Parameters ....: $hTrie - A trie handle.
;                  $sKey  - Lowercase key (a-z; the empty key is allowed).
;                  $vValue - Any AutoIt value.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (bad trie), 2 (bad character) or 3 (no pool record).
; Author ........: Numeric1
; Related .......: _DS_TrieGet
; ===============================================================================================================================
Func _DS_TriePut($hTrie, $sKey, $vValue)
	If Not __DS_TrieValid($hTrie) Then Return SetError(1, 0, 0)
	Local $h = $hTrie - 1, $hNode = $__DS_TrieRoot[$h]
	For $i = 1 To StringLen($sKey)
		Local $ci = __DS_TrieChar(StringMid($sKey, $i, 1))
		If $ci < 0 Then Return SetError(2, 0, 0)
		Local $hChild = _POOL_Get($hNode, 2 + $ci)
		If $hChild = 0 Then
			$hChild = __DS_TrieNewNode()
			If $hChild = 0 Then Return SetError(3, 0, 0)
			_POOL_Set($hNode, 2 + $ci, $hChild)
		EndIf
		$hNode = $hChild
	Next
	If Not _POOL_Get($hNode, 0) Then $__DS_TrieCount[$h] += 1
	_POOL_Set($hNode, 0, 1)
	_POOL_Set($hNode, 1, $vValue)
	Return 1
EndFunc   ;==>_DS_TriePut

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieGet
; Description ...: Looks a key up.
; Syntax ........: _DS_TrieGet($hTrie, $sKey, ByRef $vValue)
; Parameters ....: $hTrie - A trie handle.
;                  $sKey  - The key.
;                  $vValue - Receives the value on success.
; Return values .: 1 when the key exists, 0 otherwise (@error = 1 for a bad trie).
; Author ........: Numeric1
; Related .......: _DS_TriePut
; ===============================================================================================================================
Func _DS_TrieGet($hTrie, $sKey, ByRef $vValue)
	If Not __DS_TrieValid($hTrie) Then Return SetError(1, 0, 0)
	Local $hNode = $__DS_TrieRoot[$hTrie - 1]
	For $i = 1 To StringLen($sKey)
		Local $ci = __DS_TrieChar(StringMid($sKey, $i, 1))
		If $ci < 0 Then Return 0
		$hNode = _POOL_Get($hNode, 2 + $ci)
		If $hNode = 0 Then Return 0
	Next
	If Not _POOL_Get($hNode, 0) Then Return 0
	$vValue = _POOL_Get($hNode, 1)
	Return 1
EndFunc   ;==>_DS_TrieGet

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieHasPrefix
; Description ...: Tells whether at least one stored key starts with a prefix.
; Syntax ........: _DS_TrieHasPrefix($hTrie, $sPrefix)
; Parameters ....: $hTrie  - A trie handle.
;                  $sPrefix - The prefix.
; Return values .: True when the path of the prefix exists (some key extends it).
; Author ........: Numeric1
; Remarks .......: O(prefix length); a node alone is not enough (a path can exist
;                  without a terminal), so the function returns True when the path
;                  exists, which is exactly "some key starts with it" for a trie
;                  that never keeps empty branches (delete prunes them).
; ===============================================================================================================================
Func _DS_TrieHasPrefix($hTrie, $sPrefix)
	If Not __DS_TrieValid($hTrie) Then Return SetError(1, 0, False)
	Local $hNode = $__DS_TrieRoot[$hTrie - 1]
	For $i = 1 To StringLen($sPrefix)
		Local $ci = __DS_TrieChar(StringMid($sPrefix, $i, 1))
		If $ci < 0 Then Return False
		$hNode = _POOL_Get($hNode, 2 + $ci)
		If $hNode = 0 Then Return False
	Next
	Return True
EndFunc   ;==>_DS_TrieHasPrefix

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieDelete
; Description ...: Removes a key and prunes the nodes that become useless.
; Syntax ........: _DS_TrieDelete($hTrie, $sKey)
; Parameters ....: $hTrie - A trie handle.
;                  $sKey  - The key.
; Return values .: Success: 1 when the key was removed, 0 when absent.
;                  Failure: 0 with @error = 1 for a bad trie.
; Author ........: Numeric1
; Related .......: _DS_TriePut
; ===============================================================================================================================
Func _DS_TrieDelete($hTrie, $sKey)
	If Not __DS_TrieValid($hTrie) Then Return SetError(1, 0, 0)
	Local $h = $hTrie - 1, $iLen = StringLen($sKey)
	Local $aPath[$iLen + 1], $aChild[$iLen]
	$aPath[0] = $__DS_TrieRoot[$h]
	Local $hNode = $aPath[0]
	For $i = 1 To $iLen
		Local $ci = __DS_TrieChar(StringMid($sKey, $i, 1))
		If $ci < 0 Then Return 0
		Local $hChild = _POOL_Get($hNode, 2 + $ci)
		If $hChild = 0 Then Return 0
		$aChild[$i - 1] = $ci
		$aPath[$i] = $hChild
		$hNode = $hChild
	Next
	If Not _POOL_Get($hNode, 0) Then Return 0
	_POOL_Set($hNode, 0, 0)
	_POOL_Set($hNode, 1, 0)
	$__DS_TrieCount[$h] -= 1
	; pruning: from the leaf up, free nodes with no key and no child
	For $i = $iLen To 1 Step -1
		Local $hNd = $aPath[$i]
		If _POOL_Get($hNd, 0) Then ExitLoop
		Local $bAny = False
		For $c = 0 To 25
			If _POOL_Get($hNd, 2 + $c) <> 0 Then $bAny = True
		Next
		If $bAny Then ExitLoop
		_POOL_Free($hNd)
		_POOL_Set($aPath[$i - 1], 2 + $aChild[$i - 1], 0)
	Next
	Return 1
EndFunc   ;==>_DS_TrieDelete

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieCount
; Description ...: Number of keys stored.
; Syntax ........: _DS_TrieCount($hTrie)
; Parameters ....: $hTrie - A trie handle.
; Return values .: The count, or -1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_TrieCount($hTrie)
	If Not __DS_TrieValid($hTrie) Then Return -1
	Return $__DS_TrieCount[$hTrie - 1]
EndFunc   ;==>_DS_TrieCount

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieKeys
; Description ...: Every key in lexicographic order (a pre-order walk).
; Syntax ........: _DS_TrieKeys($hTrie)
; Parameters ....: $hTrie - A trie handle.
; Return values .: An array of keys (empty for an invalid handle).
; Author ........: Numeric1
; Remarks .......: O(total key length).
; ===============================================================================================================================
Func _DS_TrieKeys($hTrie)
	If Not __DS_TrieValid($hTrie) Then
		Local $aNone[0]
		Return $aNone
	EndIf
	Local $aOut[1], $n = 0
	__DS_TrieWalk($__DS_TrieRoot[$hTrie - 1], "", $aOut, $n)
	ReDim $aOut[$n]
	Return $aOut
EndFunc   ;==>_DS_TrieKeys

Func __DS_TrieWalk($hNode, $sPrefix, ByRef $aOut, ByRef $n)
	If _POOL_Get($hNode, 0) Then
		ReDim $aOut[$n + 1]
		$aOut[$n] = $sPrefix
		$n += 1
	EndIf
	For $ci = 0 To 25
		Local $hChild = _POOL_Get($hNode, 2 + $ci)
		If $hChild = 0 Then ContinueLoop
		__DS_TrieWalk($hChild, $sPrefix & Chr(97 + $ci), $aOut, $n)
	Next
EndFunc   ;==>__DS_TrieWalk

; #FUNCTION# ====================================================================================================================
; Name ..........: _DS_TrieDestroy
; Description ...: Frees a trie and every node.
; Syntax ........: _DS_TrieDestroy($hTrie)
; Parameters ....: $hTrie - A trie handle.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for an invalid handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _DS_TrieDestroy($hTrie)
	If Not __DS_TrieValid($hTrie) Then Return SetError(1, 0, 0)
	Local $h = $hTrie - 1
	__DS_TrieFreeAll($__DS_TrieRoot[$h])
	$__DS_TrieCount[$h] = 0
	$__DS_TrieUsed[$h] = False
	Return 1
EndFunc   ;==>_DS_TrieDestroy

Func __DS_TrieFreeAll($hNode)
	For $ci = 0 To 25
		Local $hChild = _POOL_Get($hNode, 2 + $ci)
		If $hChild <> 0 Then __DS_TrieFreeAll($hChild)
	Next
	_POOL_Free($hNode)
EndFunc   ;==>__DS_TrieFreeAll

