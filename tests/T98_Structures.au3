#Region ; T98 - self-test of the Structures libraries (Pool.au3, DataStructures.au3).
;
; Checks every public function against a reference model: the heap against a
; sorted array, the LRU cache against a last-use model, the pool against a list
; of live handles (including stale-handle detection).
#EndRegion

#include "_Lib.au3"
#include "../Pool.au3"
#include "../DataStructures.au3"

T_Init("T98_Structures")
T_Seed(98)

; some key of the model starts with the prefix?
Func __AnyPrefix($m, $sPrefix)
	Local $aKeys = MapKeys($m)
	For $k = 0 To UBound($aKeys) - 1
		If StringLeft($aKeys[$k], StringLen($sPrefix)) = $sPrefix Then Return True
	Next
	Return False
EndFunc   ;==>__AnyPrefix

; --- 1. heap ---------------------------------------------------------------------
Local $hHeap = _DS_HeapCreate()
T_Check($hHeap > 0, "tas cree")
Local $aPushed[300]
For $k = 0 To 299
	Local $prio = T_RandInt(0, 1000)
	$aPushed[$k] = $prio
	_DS_HeapPush($hHeap, $prio, $prio)
Next
T_Check(_DS_HeapSize($hHeap) = 300, "taille du tas = 300")
Local $aPopped[300], $bOrdered = True
For $k = 0 To 299
	$aPopped[$k] = _DS_HeapPop($hHeap)
	If $k > 0 Then
		If $aPopped[$k] < $aPopped[$k - 1] Then $bOrdered = False
	EndIf
Next
T_Check($bOrdered, "les elements sortent par priorite croissante")
; meme multiensemble que l'entree
For $i = 0 To 299
	For $j = $i + 1 To 299
		If $aPushed[$j] < $aPushed[$i] Then
			Local $t = $aPushed[$i]
			$aPushed[$i] = $aPushed[$j]
			$aPushed[$j] = $t
		EndIf
	Next
Next
Local $bSame = True
For $k = 0 To 299
	If $aPopped[$k] <> $aPushed[$k] Then $bSame = False
Next
T_Check($bSame, "le tas rend exactement les 300 valeurs poussees")
Local $iEmpty = _DS_HeapPop($hHeap)
T_Check($iEmpty = 0 And @error = 2, "depiler un tas vide : erreur 2")

; deux tas independants
Local $hHeap2 = _DS_HeapCreate()
_DS_HeapPush($hHeap, 5, "a")
_DS_HeapPush($hHeap2, 1, "b")
T_Check(_DS_HeapPeek($hHeap) = "a" And _DS_HeapPeek($hHeap2) = "b", "deux tas independants")
_DS_HeapDestroy($hHeap2)
T_Check(_DS_HeapSize($hHeap2) = -1, "tas detruit : taille -1")
_DS_HeapDestroy($hHeap)

; --- 2. LRU cache contre un modele ------------------------------------------------
Local $hLru = _DS_LruCreate(4)
Local $mModel[], $mLast[]
Local $iHits = 0, $iMiss = 0, $iEvictions = 0, $iEvictOk = 0, $bModelOk = True
For $t = 1 To 2000
	Local $key = "k" & T_RandInt(0, 9)
	If T_RandInt(0, 1) = 0 Then
		Local $val
		Local $bHit = _DS_LruGet($hLru, $key, $val)
		If MapExists($mModel, $key) Then
			$iHits += 1
			If Not $bHit Then $bModelOk = False
			If $val <> $mModel[$key] Then $bModelOk = False
			$mLast[$key] = $t
		Else
			$iMiss += 1
			If $bHit Then $bModelOk = False
		EndIf
	Else
		Local $newVal = "v" & $t
		Local $sEvicted = _DS_LruPut($hLru, $key, $newVal)
		If MapExists($mModel, $key) Then
			$mModel[$key] = $newVal
			$mLast[$key] = $t
		Else
			If UBound(MapKeys($mModel)) >= 4 Then
				; le modele evince la cle la moins recemment utilisee
				Local $sOldest = "", $iOldest = 1e18
				Local $aKeys = MapKeys($mModel)
				For $k = 0 To UBound($aKeys) - 1
					If $mLast[$aKeys[$k]] < $iOldest Then
						$iOldest = $mLast[$aKeys[$k]]
						$sOldest = $aKeys[$k]
					EndIf
				Next
				$iEvictions += 1
				If $sEvicted = $sOldest Then $iEvictOk += 1
				MapRemove($mModel, $sOldest)
				MapRemove($mLast, $sOldest)
			EndIf
			$mModel[$key] = $newVal
			$mLast[$key] = $t
		EndIf
	EndIf
	If _DS_LruSize($hLru) <> UBound(MapKeys($mModel)) Then $bModelOk = False
	If _DS_LruSize($hLru) > 4 Then $bModelOk = False
Next
T_Check($bModelOk, "LRU : tailles et contenus toujours coherents avec le modele")
T_Log("LRU : " & $iHits & " hits, " & $iMiss & " misses, " & $iEvictions & " evictions (toutes correctes : " & $iEvictOk & ")")
T_Check($iEvictOk = $iEvictions, "la cle evincee est toujours la moins recemment utilisee")

; deux caches independants
Local $hLru2 = _DS_LruCreate(2)
_DS_LruPut($hLru, "x", 1)
_DS_LruPut($hLru2, "x", 2)
Local $v1, $v2
_DS_LruGet($hLru, "x", $v1)
_DS_LruGet($hLru2, "x", $v2)
T_Check($v1 = 1 And $v2 = 2, "deux caches independants")
_DS_LruDestroy($hLru2)
T_Check(_DS_LruSize($hLru2) = -1, "cache detruit : taille -1")
_DS_LruDestroy($hLru)

; --- 3. ordered map (skip list) contre un modele Map -------------------------------
Local $hSkip = _DS_SkipCreate()
T_Check($hSkip > 0, "skip list creee")
Local $mRef[], $bSkipOk = True
For $t = 1 To 1500
	Local $key = "k" & T_RandInt(0, 99)
	Switch T_RandInt(0, 2)
		Case 0
			_DS_SkipPut($hSkip, $key, $t)
			$mRef[$key] = $t
		Case 1
			Local $vv
			Local $hit = _DS_SkipGet($hSkip, $key, $vv)
			If MapExists($mRef, $key) Then
				If Not $hit Then $bSkipOk = False
				If $hit And $vv <> $mRef[$key] Then $bSkipOk = False
			Else
				If $hit Then $bSkipOk = False
			EndIf
		Case 2
			Local $del = _DS_SkipDelete($hSkip, $key)
			If MapExists($mRef, $key) Then
				If Not $del Then $bSkipOk = False
				MapRemove($mRef, $key)
			Else
				If $del Then $bSkipOk = False
			EndIf
	EndSwitch
Next
T_Check($bSkipOk, "skip list : 1500 operations coherentes avec le modele Map")
T_Check(_DS_SkipSize($hSkip) = UBound(MapKeys($mRef)), "skip list : taille = modele")
Local $aItems = _DS_SkipItems($hSkip)
Local $bOrdered = True, $bContent = True
For $k = 0 To UBound($aItems) - 1
	If $k > 0 Then
		If StringCompare($aItems[$k - 1][0], $aItems[$k][0]) >= 0 Then $bOrdered = False
	EndIf
	If Not MapExists($mRef, $aItems[$k][0]) Then
		$bContent = False
	ElseIf $mRef[$aItems[$k][0]] <> $aItems[$k][1] Then
		$bContent = False
	EndIf
Next
T_Check($bOrdered, "skip list : items en ordre croissant de cle")
T_Check($bContent, "skip list : contenu identique au modele")
T_Check(UBound($aItems) = UBound(MapKeys($mRef)), "skip list : toutes les cles sont la")
_DS_SkipDestroy($hSkip)
T_Check(_DS_SkipSize($hSkip) = -1, "skip list detruite : taille -1")

; --- 4. Bloom filter -------------------------------------------------------------
Local $hBloom = _DS_BloomCreate(2048, 3)
T_Check($hBloom > 0, "filtre de Bloom cree")
For $k = 1 To 200
	_DS_BloomAdd($hBloom, "membre" & $k)
Next
Local $iNoFalseNeg = 0
For $k = 1 To 200
	If _DS_BloomHas($hBloom, "membre" & $k) Then $iNoFalseNeg += 1
Next
T_Check($iNoFalseNeg = 200, "aucun faux negatif sur les 200 membres")
Local $iFalsePos = 0, $iProbes = 5000
For $k = 1 To $iProbes
	If _DS_BloomHas($hBloom, "absent" & $k) Then $iFalsePos += 1
Next
Local $fMeasured = $iFalsePos / $iProbes
Local $fTheory = (1 - Exp(-3 * 200 / 2048)) ^ 3
T_Log("Bloom : faux positifs mesures = " & Round($fMeasured, 4) & "  theorie = " & Round($fTheory, 4))
T_Check(Abs($fMeasured - $fTheory) < 0.01, "taux de faux positifs conforme a (1 - e^(-kn/m))^k")
T_Check(_DS_BloomBestHashes(2048, 200) = 7, "k optimal pour m=2048, n=200 : 7")
_DS_BloomDestroy($hBloom)

; --- 5. trie contre un modele Map --------------------------------------------------
Local $hTrie = _DS_TrieCreate()
T_Check($hTrie > 0, "trie cree")
Local $mWords[]
For $k = 1 To 120
	Local $word = ""
	For $c = 1 To T_RandInt(1, 5)
		$word &= Chr(97 + T_RandInt(0, 3)) ; alphabet a-d
	Next
	_DS_TriePut($hTrie, $word, $k)
	$mWords[$word] = $k
Next
Local $bTrieGet = True
Local $aWords = MapKeys($mWords)
For $k = 0 To UBound($aWords) - 1
	Local $val
	If Not _DS_TrieGet($hTrie, $aWords[$k], $val) Then $bTrieGet = False
	If $val <> $mWords[$aWords[$k]] Then $bTrieGet = False
Next
T_Check($bTrieGet, "trie : toutes les cles retrouvees avec leur valeur")
Local $val
T_Check(Not _DS_TrieGet($hTrie, "zzz", $val), "trie : cle absente rejetee")
T_Check(_DS_TrieCount($hTrie) = UBound(MapKeys($mWords)), "trie : nombre de cles = modele")
T_Check(_DS_TrieHasPrefix($hTrie, "a") = __AnyPrefix($mWords, "a"), "trie : prefixe 'a' correct")
T_Check(_DS_TrieHasPrefix($hTrie, "d") = __AnyPrefix($mWords, "d"), "trie : prefixe 'd' correct")
T_Check(Not _DS_TrieHasPrefix($hTrie, "e"), "trie : aucun mot ne commence par 'e'")
; cles triees
Local $aKeys = _DS_TrieKeys($hTrie), $bSorted = True
For $k = 1 To UBound($aKeys) - 1
	If StringCompare($aKeys[$k - 1], $aKeys[$k]) >= 0 Then $bSorted = False
Next
T_Check($bSorted, "trie : cles en ordre lexicographique")
T_Check(UBound($aKeys) = UBound($aWords), "trie : toutes les cles listees")
; suppression de la moitie des mots
Local $iDel = 0, $iDeleted = 0
For $k = 0 To UBound($aWords) - 1
	If Mod($k, 2) = 0 Then
		If _DS_TrieDelete($hTrie, $aWords[$k]) Then $iDeleted += 1
		MapRemove($mWords, $aWords[$k])
		$iDel += 1
	EndIf
Next
T_Check($iDeleted = $iDel, "trie : " & $iDel & " suppressions reussies")
T_Check(_DS_TrieCount($hTrie) = UBound(MapKeys($mWords)), "trie : taille apres suppression")
Local $bGone = True
For $k = 0 To UBound($aWords) - 1
	If Mod($k, 2) <> 0 Then ContinueLoop
	If _DS_TrieGet($hTrie, $aWords[$k], $val) Then $bGone = False
Next
T_Check($bGone, "trie : les cles supprimees sont absentes")
_DS_TrieDestroy($hTrie)
T_Check(_DS_TrieCount($hTrie) = -1, "trie detruit : count -1")

; --- 6. KD-tree contre la force brute ---------------------------------------------
Local $hKd = _DS_KdCreate()
T_Check($hKd > 0, "KD-tree cree")
Local $aPts[200][2]
For $k = 0 To 199
	$aPts[$k][0] = T_RngRange(0, 100)
	$aPts[$k][1] = T_RngRange(0, 100)
	_DS_KdInsert($hKd, $aPts[$k][0], $aPts[$k][1])
Next
T_Check(_DS_KdSize($hKd) = 200, "KD-tree : 200 points")
; plus proche voisin
Local $iNearOk = 0
For $t = 1 To 100
	Local $qx = T_RngRange(0, 100), $qy = T_RngRange(0, 100)
	Local $bd = 1e18
	For $k = 0 To 199
		Local $d = ($aPts[$k][0] - $qx) ^ 2 + ($aPts[$k][1] - $qy) ^ 2
		If $d < $bd Then $bd = $d
	Next
	Local $nx, $ny, $nd
	_DS_KdNearest($hKd, $qx, $qy, $nx, $ny, $nd)
	If Abs($nd - $bd) < 1e-9 Then $iNearOk += 1
Next
T_Check($iNearOk = 100, "plus proche voisin = force brute sur 100 requetes")
; requete rectangulaire
Local $iRangeOk = 0
For $t = 1 To 20
	Local $x0 = T_RngRange(0, 60), $y0 = T_RngRange(0, 60)
	Local $x1 = $x0 + T_RngRange(5, 40), $y1 = $y0 + T_RngRange(5, 40)
	Local $cnt = 0
	For $k = 0 To 199
		If $aPts[$k][0] >= $x0 And $aPts[$k][0] <= $x1 And $aPts[$k][1] >= $y0 And $aPts[$k][1] <= $y1 Then $cnt += 1
	Next
	Local $aRes = _DS_KdRange($hKd, $x0, $y0, $x1, $y1)
	If UBound($aRes) = $cnt Then $iRangeOk += 1
Next
T_Check($iRangeOk = 20, "requete rectangulaire = force brute sur 20 rectangles")
_DS_KdDestroy($hKd)
T_Check(_DS_KdSize($hKd) = -1, "KD-tree detruit : taille -1")

; --- 7. HyperLogLog : estimation du nombre d'elements distincts --------------------
Local $hHll = _DS_HllCreate(128)
T_Check($hHll > 0, "HyperLogLog cree (128 registres)")
T_Check(_DS_HllEstimate($hHll) = 0, "vide : estimation 0")
; plage principale de l'estimateur (pour n tres petit, le comptage lineaire
; depend fortement de l'uniformite du hash d'un hash jouet)
Local $aN[3] = [2000, 20000, 50000]
Local $bHllOk = True
For $ni = 0 To 2
	Local $n = $aN[$ni]
	For $k = 1 To $n
		_DS_HllAdd($hHll, "element" & $k)
	Next
	Local $fEst = _DS_HllEstimate($hHll)
	Local $fRel = Abs($fEst - $n) / $n
	T_Log("HLL n=" & $n & " : estimation = " & Round($fEst, 1) & "  erreur relative = " & Round($fRel, 3))
	If $fRel > 0.3 Then $bHllOk = False ; ~3 sigma pour m = 128 (sigma ~ 9%)
Next
T_Check($bHllOk, "estimations a moins de 3 sigma de la vraie valeur")
; ajouter des doublons ne change rien
Local $fBefore = _DS_HllEstimate($hHll)
For $k = 1 To 1000
	_DS_HllAdd($hHll, "element" & $k)
Next
T_Check(Abs(_DS_HllEstimate($hHll) - $fBefore) < 1e-9, "les doublons ne changent pas l'estimation")
T_Check(_DS_HllCreate(100) = 0, "taille non puissance de 2 refusee")
_DS_HllDestroy($hHll)
T_Check(_DS_HllEstimate($hHll) = -1, "HLL detruit : estimation -1")

; --- 8. pool : churn aleatoire, generations --------------------------------------
_POOL_Init(3, 4)
Local $aLive[1], $nLive = 0, $aDead[1], $nDead = 0
For $t = 1 To 2000
	If T_RandInt(0, 2) = 0 Or $nLive = 0 Then
		Local $h = _POOL_Alloc()
		If $h = 0 Then ContinueLoop
		_POOL_Set($h, 0, $t)
		_POOL_Set($h, 1, "x" & $t)
		ReDim $aLive[$nLive + 1]
		$aLive[$nLive] = $h
		$nLive += 1
	Else
		Local $i = T_RandInt(0, $nLive - 1)
		Local $h = $aLive[$i]
		_POOL_Free($h)
		ReDim $aDead[$nDead + 1]
		$aDead[$nDead] = $h
		$nDead += 1
		For $k = $i To $nLive - 2
			$aLive[$k] = $aLive[$k + 1]
		Next
		$nLive -= 1
	EndIf
Next
Local $bLive = True, $bDeadOk = True
For $k = 0 To $nLive - 1
	If Not _POOL_Alive($aLive[$k]) Then $bLive = False
Next
For $k = 0 To $nDead - 1
	If _POOL_Alive($aDead[$k]) Then $bDeadOk = False
Next
T_Log("pool : " & $nLive & " vivants, " & $nDead & " liberes, capacite " & _POOL_Capacity())
T_Check(_POOL_Count() = $nLive, "le compteur du pool egale le nombre de vivants")
T_Check($bLive, "tous les handles vivants le sont encore")
T_Check($bDeadOk, "aucun handle libere ne redevient vivant (generations)")
T_Check(_POOL_Capacity() > 4, "le pool a grandi au-dela de sa capacite initiale")
T_Check(Not _POOL_Alive(0), "le handle 0 est invalide")

; erreurs proprement signalees
Local $hOne = _POOL_Alloc()
Local $iR = _POOL_Set($hOne, 99, 1)
Local $iErr = @error
T_Check($iR = 0 And $iErr = 2, "champ hors bornes : 0 avec @error = 2")
_POOL_Free($hOne)
Local $iR2 = _POOL_Get($hOne, 0)
Local $iErr2 = @error
T_Check($iR2 = 0 And $iErr2 = 1, "handle libere : 0 avec @error = 1")

T_Close()
