; #INDEX# =======================================================================================================================
; Title .........: OrderedMap UDF
; AutoIt Version : 3.3.18+
; Language .......: English (ASCII code, English comments)
; Version ........: 1.0.0
; Modified .......: 2026-12-20
; Description ...: The one container to rule them: an ordered dictionary that is at the
;                  same time an associative array, an ordered list, a set and an LRU cache.
;                  String keys are hashed into a bucket table (chained), the entries are
;                  also kept in a doubly linked list in insertion (or access) order, so
;                  every operation is O(1) whatever the size, with an optional capacity
;                  that evicts the oldest entry.
; Author ........: Numeric1
; Link ..........: https://github.com/Numeric3
; License .......: MIT, Copyright (c) 2026 Numeric1. Keep this header in any copy.
; -------------------------------------------------------------------------------------------------------------------------------
; FUNCTION INDEX
;   Lifetime
;     _OM_Clear($hOm)                                                    : remove every entry
;     _OM_Create([$iCapacity, $bAccessOrder])                              : new map, handle
;     _OM_Destroy($hOm)                                                  : free it
;     _OM_Size($hOm)                                                     : number of entries
;   Entries
;     _OM_Contains($hOm, $sKey)                                           : 1 / 0
;     _OM_Delete($hOm, $sKey)                                             : 1 when removed
;     _OM_Get($hOm, $sKey, ByRef $vValue)                                 : 1 on a hit
;     _OM_Keys($hOm)                                                     : keys in order
;     _OM_Put($hOm, $sKey, $vValue)                                       : insert/update, evicted key
; -------------------------------------------------------------------------------------------------------------------------------
; ===============================================================================================================================
; Requirements: AutoIt 3.3.18+. No external dependency.
;
; Design notes:
;   WHY THIS IS THE "GRAIL"
;     AutoIt only ships arrays (O(n) insert/delete, copied by value) and Maps (fast but
;     unordered, no eviction). One structure with a hash index PLUS an intrusive linked
;     list gives every classic container at once:
;       dictionary    : _OM_Get / _OM_Put
;       ordered list  : _OM_Keys (insertion order)
;       set           : keys with an empty value
;       LRU cache     : access order + capacity (_OM_Create($iCapacity, True))
;       queue / deque : the linked list itself (head = newest, tail = oldest)
;     Every operation is O(1) on average; the entries are Pool.au3 records (handles, no
;     array copy); the bucket table is fixed (1024 chains, load factor <= 4 at 4096).
;   POOL
;     The pool is initialized on first use ONLY if it is empty, so OrderedMap and
;     DataStructures can coexist in one script (never call _POOL_Init yourself while
;     entries are alive).
;   KEYS
;     Keys are strings compared case-SENSITIVELY (==), unlike AutoIt's = operator.
; ===============================================================================================================================

#include-once
#include "Pool.au3"

Global Const $OM_MAX_MAPS = 8, $OM_BUCKETS = 1024
; node fields: 0 key, 1 value, 2 prev, 3 next, 4 next-in-bucket
Global $__OM_Head[$OM_MAX_MAPS], $__OM_Tail[$OM_MAX_MAPS], $__OM_Size[$OM_MAX_MAPS]
Global $__OM_Cap[$OM_MAX_MAPS], $__OM_Access[$OM_MAX_MAPS], $__OM_Used[$OM_MAX_MAPS]
Global $__OM_Bucket[$OM_MAX_MAPS][$OM_BUCKETS], $__OM_Ready = False

Func __OM_EnsureInit()
	If $__OM_Ready Then Return
	If _POOL_Capacity() = 0 Then _POOL_Init(32, 256) ; same field count as DataStructures: both can coexist
	$__OM_Ready = True
EndFunc   ;==>__OM_EnsureInit

Func __OM_Valid($hOm)
	If $hOm < 1 Or $hOm > $OM_MAX_MAPS Then Return False
	Return $__OM_Used[$hOm - 1]
EndFunc   ;==>__OM_Valid

Func __OM_Norm32($x)
	If $x < 0 Then $x += 2 ^ 32
	Return $x
EndFunc   ;==>__OM_Norm32

; polynomial hash + avalanche (same family as DataStructures) reduced to the table
Func __OM_Hash($sKey)
	Local $x = 0
	For $i = 1 To StringLen($sKey)
		$x = Mod($x * 65599 + Asc(StringMid($sKey, $i, 1)), 2147483647)
	Next
	$x = __OM_Norm32(BitXOR($x, BitShift($x, 13)))
	$x = __OM_Norm32(BitXOR($x, BitShift($x, -7)))
	$x = __OM_Norm32(BitXOR($x, BitShift($x, 17)))
	Return Mod($x, $OM_BUCKETS)
EndFunc   ;==>__OM_Hash

; node of the key (0 if absent); keys compared case-sensitively
Func __OM_Find($h, $sKey)
	Local $hNode = $__OM_Bucket[$h][__OM_Hash($sKey)]
	While $hNode <> 0
		If _POOL_Get($hNode, 0) == $sKey Then Return $hNode
		$hNode = _POOL_Get($hNode, 4)
	WEnd
	Return 0
EndFunc   ;==>__OM_Find

Func __OM_PushFront($h, $hNode)
	_POOL_Set($hNode, 2, 0)
	_POOL_Set($hNode, 3, $__OM_Head[$h])
	If $__OM_Head[$h] <> 0 Then _POOL_Set($__OM_Head[$h], 2, $hNode)
	$__OM_Head[$h] = $hNode
	If $__OM_Tail[$h] = 0 Then $__OM_Tail[$h] = $hNode
EndFunc   ;==>__OM_PushFront

Func __OM_ListRemove($h, $hNode)
	Local $iPrev = _POOL_Get($hNode, 2), $iNext = _POOL_Get($hNode, 3)
	If $iPrev <> 0 Then
		_POOL_Set($iPrev, 3, $iNext)
	Else
		$__OM_Head[$h] = $iNext
	EndIf
	If $iNext <> 0 Then
		_POOL_Set($iNext, 2, $iPrev)
	Else
		$__OM_Tail[$h] = $iPrev
	EndIf
EndFunc   ;==>__OM_ListRemove

; retire un noeud de la liste ET de sa chaine de hachage, puis le libere
Func __OM_Unlink($h, $hNode)
	Local $iBucket = __OM_Hash(_POOL_Get($hNode, 0))
	Local $iPrev = 0, $iCur = $__OM_Bucket[$h][$iBucket]
	While $iCur <> 0
		If $iCur = $hNode Then
			Local $iNext = _POOL_Get($iCur, 4)
			If $iPrev = 0 Then
				$__OM_Bucket[$h][$iBucket] = $iNext
			Else
				_POOL_Set($iPrev, 4, $iNext)
			EndIf
			ExitLoop
		EndIf
		$iPrev = $iCur
		$iCur = _POOL_Get($iCur, 4)
	WEnd
	__OM_ListRemove($h, $hNode)
	_POOL_Free($hNode)
	$__OM_Size[$h] -= 1
EndFunc   ;==>__OM_Unlink

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Create
; Description ...: Creates an empty ordered map.
; Syntax ........: _OM_Create([$iCapacity = 64[, $bAccessOrder = False]])
; Parameters ....: $iCapacity   - Maximum entries before the oldest is evicted (>= 1).
;                  $bAccessOrder - True: a read or an update moves the entry to the front
;                  (LRU order); False: insertion order.
; Return values .: Success: the map handle (1-based).
;                  Failure: 0 with @error = 1 when the 8 maps are used.
; Author ........: Numeric1
; Remarks .......: Self-test: Theoremes\T89_OrderedMap.au3.
; Related .......: _OM_Destroy, _OM_Put
; ===============================================================================================================================
Func _OM_Create($iCapacity = 64, $bAccessOrder = False)
	__OM_EnsureInit()
	If $iCapacity < 1 Then $iCapacity = 1
	For $h = 0 To $OM_MAX_MAPS - 1
		If $__OM_Used[$h] Then ContinueLoop
		$__OM_Used[$h] = True
		$__OM_Head[$h] = 0
		$__OM_Tail[$h] = 0
		$__OM_Size[$h] = 0
		$__OM_Cap[$h] = $iCapacity
		$__OM_Access[$h] = $bAccessOrder
		For $b = 0 To $OM_BUCKETS - 1
			$__OM_Bucket[$h][$b] = 0
		Next
		Return $h + 1
	Next
	Return SetError(1, 0, 0)
EndFunc   ;==>_OM_Create

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Put
; Description ...: Inserts or updates a key. On insert beyond the capacity, the oldest
;                  entry (tail) is evicted.
; Syntax ........: _OM_Put($hOm, $sKey, $vValue)
; Parameters ....: $hOm  - A map handle.
;                  $sKey - String key (case-sensitive).
;                  $vValue - Any AutoIt value.
; Return values .: Success: "" (no eviction) or the key that was evicted.
;                  Failure: "" with @error = 1 (bad map) or 2 (no pool record).
; Author ........: Numeric1
; Remarks .......: O(1) on average. An update keeps the position in insertion order, or
;                  moves the entry to the front in access order.
; Related .......: _OM_Get, _OM_Delete
; ===============================================================================================================================
Func _OM_Put($hOm, $sKey, $vValue)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, "")
	Local $h = $hOm - 1
	Local $hNode = __OM_Find($h, $sKey)
	If $hNode <> 0 Then
		_POOL_Set($hNode, 1, $vValue)
		If $__OM_Access[$h] Then
			__OM_ListRemove($h, $hNode)
			__OM_PushFront($h, $hNode)
		EndIf
		Return ""
	EndIf
	Local $hNew = _POOL_Alloc()
	If $hNew = 0 Then Return SetError(2, 0, "")
	_POOL_Set($hNew, 0, $sKey)
	_POOL_Set($hNew, 1, $vValue)
	Local $iBucket = __OM_Hash($sKey)
	_POOL_Set($hNew, 4, $__OM_Bucket[$h][$iBucket])
	$__OM_Bucket[$h][$iBucket] = $hNew
	__OM_PushFront($h, $hNew)
	$__OM_Size[$h] += 1
	Local $sEvicted = ""
	If $__OM_Size[$h] > $__OM_Cap[$h] Then
		Local $hOld = $__OM_Tail[$h]
		$sEvicted = _POOL_Get($hOld, 0)
		__OM_Unlink($h, $hOld)
	EndIf
	Return $sEvicted
EndFunc   ;==>_OM_Put

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Get
; Description ...: Looks a key up (moves it to the front in access order).
; Syntax ........: _OM_Get($hOm, $sKey, ByRef $vValue)
; Parameters ....: $hOm  - A map handle.
;                  $sKey - The key.
;                  $vValue - Receives the value on a hit.
; Return values .: 1 on a hit, 0 otherwise (@error = 1 for a bad map).
; Author ........: Numeric1
; Related .......: _OM_Put
; ===============================================================================================================================
Func _OM_Get($hOm, $sKey, ByRef $vValue)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, 0)
	Local $h = $hOm - 1
	Local $hNode = __OM_Find($h, $sKey)
	If $hNode = 0 Then Return 0
	$vValue = _POOL_Get($hNode, 1)
	If $__OM_Access[$h] Then
		__OM_ListRemove($h, $hNode)
		__OM_PushFront($h, $hNode)
	EndIf
	Return 1
EndFunc   ;==>_OM_Get

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Contains
; Description ...: Whether a key is present (does not touch the access order).
; Syntax ........: _OM_Contains($hOm, $sKey)
; Parameters ....: $hOm  - A map handle.
;                  $sKey - The key.
; Return values .: 1 or 0 (@error = 1 for a bad map).
; Author ........: Numeric1
; ===============================================================================================================================
Func _OM_Contains($hOm, $sKey)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, 0)
	Return (__OM_Find($hOm - 1, $sKey) <> 0)
EndFunc   ;==>_OM_Contains

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Delete
; Description ...: Removes a key.
; Syntax ........: _OM_Delete($hOm, $sKey)
; Parameters ....: $hOm  - A map handle.
;                  $sKey - The key.
; Return values .: 1 when the key was removed, 0 when absent (@error = 1 for a bad map).
; Author ........: Numeric1
; Remarks .......: The record goes back to the pool (its slot will be reused with a
;                  new generation, so stale node handles can never alias).
; Related .......: _OM_Put
; ===============================================================================================================================
Func _OM_Delete($hOm, $sKey)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, 0)
	Local $h = $hOm - 1
	Local $hNode = __OM_Find($h, $sKey)
	If $hNode = 0 Then Return 0
	__OM_Unlink($h, $hNode)
	Return 1
EndFunc   ;==>_OM_Delete

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Keys
; Description ...: Every key, in order (front to back: newest first in access order,
;                  insertion order otherwise).
; Syntax ........: _OM_Keys($hOm)
; Parameters ....: $hOm - A map handle.
; Return values .: An array of keys (empty for a bad handle).
; Author ........: Numeric1
; Remarks .......: O(n): this is the ordered list view of the same container.
; ===============================================================================================================================
Func _OM_Keys($hOm)
	If Not __OM_Valid($hOm) Then
		Local $aNone[0]
		Return $aNone
	EndIf
	Local $h = $hOm - 1, $aOut[1], $n = 0
	Local $hNode = $__OM_Head[$h]
	While $hNode <> 0
		ReDim $aOut[$n + 1]
		$aOut[$n] = _POOL_Get($hNode, 0)
		$n += 1
		$hNode = _POOL_Get($hNode, 3)
	WEnd
	ReDim $aOut[$n]
	Return $aOut
EndFunc   ;==>_OM_Keys

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Size
; Description ...: Number of entries.
; Syntax ........: _OM_Size($hOm)
; Parameters ....: $hOm - A map handle.
; Return values .: The size, or -1 for a bad handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _OM_Size($hOm)
	If Not __OM_Valid($hOm) Then Return -1
	Return $__OM_Size[$hOm - 1]
EndFunc   ;==>_OM_Size

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Clear
; Description ...: Removes every entry (the map stays usable).
; Syntax ........: _OM_Clear($hOm)
; Parameters ....: $hOm - A map handle.
; Return values .: 1, or 0 with @error = 1 for a bad handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _OM_Clear($hOm)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, 0)
	Local $h = $hOm - 1
	While $__OM_Head[$h] <> 0
		__OM_Unlink($h, $__OM_Head[$h])
	WEnd
	For $b = 0 To $OM_BUCKETS - 1
		$__OM_Bucket[$h][$b] = 0
	Next
	$__OM_Size[$h] = 0
	Return 1
EndFunc   ;==>_OM_Clear

; #FUNCTION# ====================================================================================================================
; Name ..........: _OM_Destroy
; Description ...: Frees a map and every entry.
; Syntax ........: _OM_Destroy($hOm)
; Parameters ....: $hOm - A map handle.
; Return values .: 1, or 0 with @error = 1 for a bad handle.
; Author ........: Numeric1
; ===============================================================================================================================
Func _OM_Destroy($hOm)
	If Not __OM_Valid($hOm) Then Return SetError(1, 0, 0)
	_OM_Clear($hOm)
	$__OM_Used[$hOm - 1] = False
	Return 1
EndFunc   ;==>_OM_Destroy




