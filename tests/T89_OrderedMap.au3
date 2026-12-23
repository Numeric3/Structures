#Region ; T89 - self-test of OrderedMap.au3 (ordered dictionary, LRU, eviction).
;
; The map is driven by 2000 random operations and compared, after every one,
; with a Map + recency-list model; then the eviction rules of the two
; orders, the case sensitivity, the independence of several maps and the
; error paths are checked.

#include "_Lib.au3"
#include "../Pool.au3"
#include "../OrderedMap.au3"

T_Init("T89_OrderedMap")

; deplace $key en tete du modele (ou l'ajoute)
Func ModelTouch($key, ByRef $aOrder, ByRef $nOrder)
	Local $idx = -1
	For $k = 0 To $nOrder - 1
		If $aOrder[$k] = $key Then $idx = $k
	Next
	If $idx >= 0 Then
		For $k = $idx To $nOrder - 2
			$aOrder[$k] = $aOrder[$k + 1]
		Next
		$nOrder -= 1
	EndIf
	ReDim $aOrder[$nOrder + 1]
	For $k = $nOrder To 1 Step -1
		$aOrder[$k] = $aOrder[$k - 1]
	Next
	$aOrder[0] = $key
	$nOrder += 1
EndFunc   ;==>ModelTouch

Func KeysEqual($hOm, $aOrder, $nOrder)
	Local $aK = _OM_Keys($hOm)
	If UBound($aK) <> $nOrder Then Return False
	For $k = 0 To $nOrder - 1
		If $aK[$k] <> $aOrder[$k] Then Return False
	Next
	Return True
EndFunc   ;==>KeysEqual

; --- 1. 2000 operations aleatoires contre un modele Map + liste de recence -------
T_Seed(89)
Local $mModel[], $aOrder[1], $nOrder = 0
Local $hOm = _OM_Create(6, True) ; capacite 6, ordre d'acces (LRU)
T_Check($hOm > 0, "carte creee")
Local $bModelOk = True
For $t = 1 To 2000
	Local $key = "k" & T_RandInt(0, 9)
	Switch T_RandInt(0, 2)
		Case 0 ; put
			Local $sEvicted = _OM_Put($hOm, $key, $t)
			$mModel[$key] = $t
			ModelTouch($key, $aOrder, $nOrder)
			If $nOrder > 6 Then
				; le plus ancien est evince par le modele
				Local $old = $aOrder[$nOrder - 1]
				If $sEvicted <> $old Then $bModelOk = False
				MapRemove($mModel, $old)
				$nOrder -= 1
				ReDim $aOrder[$nOrder + 1]
			EndIf
		Case 1 ; get
			Local $v
			Local $bHit = _OM_Get($hOm, $key, $v)
			If MapExists($mModel, $key) Then
				If Not $bHit Then
					$bModelOk = False
				Else
					If $v <> $mModel[$key] Then $bModelOk = False
					ModelTouch($key, $aOrder, $nOrder)
				EndIf
			Else
				If $bHit Then $bModelOk = False
			EndIf
		Case 2 ; delete
			Local $bDel = _OM_Delete($hOm, $key)
			If MapExists($mModel, $key) Then
				If Not $bDel Then $bModelOk = False
				MapRemove($mModel, $key)
				For $k = 0 To $nOrder - 1
					If $aOrder[$k] = $key Then
						For $q = $k To $nOrder - 2
							$aOrder[$q] = $aOrder[$q + 1]
						Next
						$nOrder -= 1
						ReDim $aOrder[$nOrder + 1]
						ExitLoop
					EndIf
				Next
			Else
				If $bDel Then $bModelOk = False
			EndIf
	EndSwitch
	If _OM_Size($hOm) <> $nOrder Then $bModelOk = False
	If Not KeysEqual($hOm, $aOrder, $nOrder) Then $bModelOk = False
Next
T_Check($bModelOk, "2000 operations : taille, valeurs et ordre LRU toujours conformes au modele")

; --- 2. ordre d'insertion : un get ne deplace pas ---------------------------------
Local $hIns = _OM_Create(4, False)
_OM_Put($hIns, "a", 1)
_OM_Put($hIns, "b", 2)
_OM_Put($hIns, "c", 3)
Local $v
_OM_Get($hIns, "a", $v) ; ne doit pas changer l'ordre
Local $aK = _OM_Keys($hIns)
T_Check($aK[0] = "c" And $aK[1] = "b" And $aK[2] = "a", "ordre d'insertion : tete = plus recent (c, b, a)")
Local $sEv = _OM_Put($hIns, "d", 4)
T_Check($sEv = "", "capacite 4 : pas encore d'eviction")
$sEv = _OM_Put($hIns, "e", 5)
T_Check($sEv = "a", "l'eviction retire le plus ancien insere (a), pas le dernier lu")
T_Check(_OM_Size($hIns) = 4, "taille plafonnee a la capacite")

; --- 3. ordre d'acces : la lecture protege ------------------------------------------
Local $hAcc = _OM_Create(3, True)
_OM_Put($hAcc, "x", 1)
_OM_Put($hAcc, "y", 2)
_OM_Put($hAcc, "z", 3)
_OM_Get($hAcc, "x", $v) ; x devient le plus recent
_OM_Put($hAcc, "w", 4)  ; doit evincer y
T_Check(_OM_Contains($hAcc, "x") And Not _OM_Contains($hAcc, "y"), "LRU : la lecture protege x, y est evince")

; --- 4. casse sensible ------------------------------------------------------------
Local $hCase = _OM_Create(10, False)
_OM_Put($hCase, "A", 1)
_OM_Put($hCase, "a", 2)
T_Check(_OM_Size($hCase) = 2, "A et a sont deux cles distinctes")
_OM_Get($hCase, "A", $v)
T_Check($v = 1, "la valeur de A n'est pas ecrasee par a")

; --- 5. plusieurs cartes independantes ------------------------------------------------
Local $h2 = _OM_Create(10, False)
_OM_Put($h2, "A", 99)
_OM_Get($hOm, "A", $v)
T_Check(Not _OM_Get($h2, "A", $v) Or $v = 99, "la seconde carte a ses propres valeurs")
T_Check(_OM_Get($hOm, "A", $v) = 0 Or $v <> 99, "les deux cartes ne partagent rien")

; --- 6. clear + reutilisation ----------------------------------------------------------
_OM_Clear($hIns)
T_Check(_OM_Size($hIns) = 0 And UBound(_OM_Keys($hIns)) = 0, "clear vide la carte")
_OM_Put($hIns, "nouveau", 1)
T_Check(_OM_Size($hIns) = 1, "la carte reste utilisable apres clear")

; --- 7. erreurs propres ------------------------------------------------------------------
Local $iBad = _OM_Get(99, "x", $v)
Local $iErr = @error
T_Check($iBad = 0 And $iErr = 1, "carte invalide : 0 avec @error = 1")
_OM_Destroy($h2)
T_Check(_OM_Size($h2) = -1, "carte detruite : taille -1")

T_Close()
