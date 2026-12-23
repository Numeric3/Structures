; #INDEX# =======================================================================================================================
; Title .........: Pool UDF
; AutoIt Version : 3.3.18+
; Language .......: English (ASCII code, English comments)
; Version ........: 1.0.0
; Modified .......: 2026-12-20
; Description ...: Handle-based record pool. AutoIt copies whole arrays when they are passed
;                  around or stored in another array; a pool keeps the data in flat global
;                  storage and hands out small integer handles instead, so containers can be
;                  passed, stored and compared in O(1) with no copy.
;                  A handle encodes the slot AND a generation: a handle to a freed slot never
;                  resolves to a new record (no ABA), it is simply dead.
; Author ........: Numeric1
; Link ..........: https://github.com/Numeric3
; License .......: MIT, Copyright (c) 2026 Numeric1. Keep this header in any copy or redistribution.
; -------------------------------------------------------------------------------------------------------------------------------
; FUNCTION INDEX (alphabetical inside each group; the full header of each one is in the file)
;   Lifetime
;     _POOL_Alive($hHandle)                                                 : is this handle still valid?
;     _POOL_Capacity()                                                     : slots reserved
;     _POOL_Count()                                                        : live records
;     _POOL_Init([$iFields, $iCapacity])                                    : (re)initialize the pool
;   Records
;     _POOL_Alloc()                                                        : new handle, 0 on failure
;     _POOL_Free($hHandle)                                                 : release, 1 or 0
;     _POOL_Generation($hHandle)                                           : generation part of a handle
;     _POOL_Get($hHandle, $iField)                                         : one field
;     _POOL_Set($hHandle, $iField, $vValue)                                : write one field, 1 or 0
;     _POOL_Slot($hHandle)                                                 : slot part of a handle
; -------------------------------------------------------------------------------------------------------------------------------
; ===============================================================================================================================
; Requirements: AutoIt 3.3.18+. No external dependency.
;
; Design notes:
;   HANDLE LAYOUT
;     handle = (generation - 1) * 65536 + slot + 1 (1-based so that 0 is never valid).
;     Slots go up to 65535 and generations wrap modulo 65535: a slot reused 65535 times
;     could alias an old handle, which is far beyond any single process lifetime.
;   GROWTH
;     The pool doubles its capacity on demand (up to 65536 slots): the 2D data array and
;     the bookkeeping arrays are ReDim'd, and the new slots join the free stack.
;   FIELDS
;     A record is a fixed number of variant fields, chosen once at _POOL_Init. Every
;     structure built on the pool (heap, LRU...) shares the same field count.
; ===============================================================================================================================

#include-once

Global $__POOL_Data[0][0]   ; [slot][field] values
Global $__POOL_Gen[0]       ; generation of each slot
Global $__POOL_Used[0]      ; slot in use
Global $__POOL_Free[0]      ; stack of free slots
Global $__POOL_FreeTop = 0
Global $__POOL_Count = 0
Global $__POOL_Cap = 0
Global $__POOL_Fields = 0

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Init
; Description ...: (Re)initializes the pool. Every handle given out before becomes dead.
; Syntax ........: _POOL_Init([$iFields = 4[, $iCapacity = 64]])
; Parameters ....: $iFields   - Number of variant fields per record (>= 1).
;                  $iCapacity - Initial number of slots (>= 1, doubles on demand).
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for bad arguments.
; Author ........: Numeric1
; Remarks .......: The structures of DataStructures.au3 initialize the pool themselves
;                  (8 fields); call _POOL_Init only before using the pool directly, or
;                  at the very start of a script.
; ===============================================================================================================================
Func _POOL_Init($iFields = 4, $iCapacity = 64)
	If $iFields < 1 Or $iCapacity < 1 Then Return SetError(1, 0, 0)
	$__POOL_Fields = $iFields
	$__POOL_Cap = $iCapacity
	$__POOL_Count = 0
	ReDim $__POOL_Data[$iCapacity][$iFields]
	ReDim $__POOL_Gen[$iCapacity]
	ReDim $__POOL_Used[$iCapacity]
	ReDim $__POOL_Free[$iCapacity]
	For $i = 0 To $iCapacity - 1
		$__POOL_Gen[$i] = 1
		$__POOL_Used[$i] = False
		$__POOL_Free[$i] = $i
	Next
	$__POOL_FreeTop = $iCapacity
	Return 1
EndFunc   ;==>_POOL_Init

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Alloc
; Description ...: Reserves a record.
; Syntax ........: _POOL_Alloc()
; Parameters ....: None.
; Return values .: Success: a new handle (never 0, never a dead handle).
;                  Failure: 0 with @error = 2 when the pool cannot grow anymore.
; Author ........: Numeric1
; Remarks .......: O(1). The record's fields start at their previous values or 0/"".
; Related .......: _POOL_Free
; ===============================================================================================================================
Func _POOL_Alloc()
	If $__POOL_FreeTop = 0 Then
		If Not __POOL_Grow() Then Return SetError(2, 0, 0)
	EndIf
	$__POOL_FreeTop -= 1
	Local $iSlot = $__POOL_Free[$__POOL_FreeTop]
	$__POOL_Used[$iSlot] = True
	$__POOL_Count += 1
	Return __POOL_Handle($iSlot)
EndFunc   ;==>_POOL_Alloc

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Free
; Description ...: Releases a record. Its handle (and every older handle of the same slot)
;                  stops being valid immediately.
; Syntax ........: _POOL_Free($hHandle)
; Parameters ....: $hHandle - A handle from _POOL_Alloc.
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 for a dead or invalid handle.
; Author ........: Numeric1
; Remarks .......: The generation of the slot is incremented: a stale handle can never
;                  resolve to a future record (ABA problem).
; Related .......: _POOL_Alloc, _POOL_Alive
; ===============================================================================================================================
Func _POOL_Free($hHandle)
	If Not _POOL_Alive($hHandle) Then Return SetError(1, 0, 0)
	Local $iSlot = _POOL_Slot($hHandle)
	$__POOL_Used[$iSlot] = False
	$__POOL_Gen[$iSlot] = Mod($__POOL_Gen[$iSlot], 65535) + 1
	$__POOL_Free[$__POOL_FreeTop] = $iSlot
	$__POOL_FreeTop += 1
	$__POOL_Count -= 1
	Return 1
EndFunc   ;==>_POOL_Free

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Alive
; Description ...: Tells whether a handle is still valid (slot in use and same generation).
; Syntax ........: _POOL_Alive($hHandle)
; Parameters ....: $hHandle - Any integer.
; Return values .: True or False.
; Author ........: Numeric1
; Remarks .......: O(1); 0 and negative values are always dead.
; Related .......: _POOL_Generation
; ===============================================================================================================================
Func _POOL_Alive($hHandle)
	Local $iSlot = _POOL_Slot($hHandle)
	If $iSlot < 0 Then Return False
	If $iSlot >= $__POOL_Cap Then Return False
	If Not $__POOL_Used[$iSlot] Then Return False
	Return _POOL_Generation($hHandle) = $__POOL_Gen[$iSlot]
EndFunc   ;==>_POOL_Alive

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Get
; Description ...: Reads one field of a record.
; Syntax ........: _POOL_Get($hHandle, $iField)
; Parameters ....: $hHandle - A live handle.
;                  $iField  - Field index, 0-based.
; Return values .: Success: the field value.
;                  Failure: 0 with @error = 1 (dead handle) or @error = 2 (bad field).
; Author ........: Numeric1
; Related .......: _POOL_Set
; ===============================================================================================================================
Func _POOL_Get($hHandle, $iField)
	If Not _POOL_Alive($hHandle) Then Return SetError(1, 0, 0)
	If $iField < 0 Or $iField >= $__POOL_Fields Then Return SetError(2, 0, 0)
	Return $__POOL_Data[_POOL_Slot($hHandle)][$iField]
EndFunc   ;==>_POOL_Get

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Set
; Description ...: Writes one field of a record.
; Syntax ........: _POOL_Set($hHandle, $iField, $vValue)
; Parameters ....: $hHandle - A live handle.
;                  $iField  - Field index, 0-based.
;                  $vValue  - Any AutoIt value (number, string, array...).
; Return values .: Success: 1.
;                  Failure: 0 with @error = 1 (dead handle) or @error = 2 (bad field).
; Author ........: Numeric1
; Related .......: _POOL_Get
; ===============================================================================================================================
Func _POOL_Set($hHandle, $iField, $vValue)
	If Not _POOL_Alive($hHandle) Then Return SetError(1, 0, 0)
	If $iField < 0 Or $iField >= $__POOL_Fields Then Return SetError(2, 0, 0)
	$__POOL_Data[_POOL_Slot($hHandle)][$iField] = $vValue
	Return 1
EndFunc   ;==>_POOL_Set

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Slot
; Description ...: Slot number encoded in a handle (without validity check).
; Syntax ........: _POOL_Slot($hHandle)
; Parameters ....: $hHandle - A handle.
; Return values .: The slot index (0-based), or -1 for 0 / negative values.
; Author ........: Numeric1
; Related .......: _POOL_Generation
; ===============================================================================================================================
Func _POOL_Slot($hHandle)
	If $hHandle <= 0 Then Return -1
	Return Mod($hHandle - 1, 65536)
EndFunc   ;==>_POOL_Slot

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Generation
; Description ...: Generation encoded in a handle (without validity check).
; Syntax ........: _POOL_Generation($hHandle)
; Parameters ....: $hHandle - A handle.
; Return values .: The generation, 1-based.
; Author ........: Numeric1
; Remarks .......: Two handles of the same slot with different generations: the older is dead.
; Related .......: _POOL_Slot, _POOL_Alive
; ===============================================================================================================================
Func _POOL_Generation($hHandle)
	If $hHandle <= 0 Then Return 0
	Return Int(($hHandle - 1) / 65536) + 1
EndFunc   ;==>_POOL_Generation

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Count
; Description ...: Number of live records.
; Syntax ........: _POOL_Count()
; Parameters ....: None.
; Return values .: The count.
; Author ........: Numeric1
; ===============================================================================================================================
Func _POOL_Count()
	Return $__POOL_Count
EndFunc   ;==>_POOL_Count

; #FUNCTION# ====================================================================================================================
; Name ..........: _POOL_Capacity
; Description ...: Number of slots currently reserved (live + free).
; Syntax ........: _POOL_Capacity()
; Parameters ....: None.
; Return values .: The capacity.
; Author ........: Numeric1
; ===============================================================================================================================
Func _POOL_Capacity()
	Return $__POOL_Cap
EndFunc   ;==>_POOL_Capacity

; --- Private -----------------------------------------------------------------------------------------------------------------
Func __POOL_Handle($iSlot)
	Return ($__POOL_Gen[$iSlot] - 1) * 65536 + $iSlot + 1
EndFunc   ;==>__POOL_Handle

Func __POOL_Grow()
	Local $iNewCap = $__POOL_Cap * 2
	If $iNewCap > 65536 Then $iNewCap = 65536
	If $iNewCap <= $__POOL_Cap Then Return False
	Local $iOldCap = $__POOL_Cap
	$__POOL_Cap = $iNewCap
	ReDim $__POOL_Data[$iNewCap][$__POOL_Fields]
	ReDim $__POOL_Gen[$iNewCap]
	ReDim $__POOL_Used[$iNewCap]
	ReDim $__POOL_Free[$iNewCap]
	For $i = $iOldCap To $iNewCap - 1
		$__POOL_Gen[$i] = 1
		$__POOL_Used[$i] = False
		$__POOL_Free[$__POOL_FreeTop] = $i
		$__POOL_FreeTop += 1
	Next
	Return True
EndFunc   ;==>__POOL_Grow
