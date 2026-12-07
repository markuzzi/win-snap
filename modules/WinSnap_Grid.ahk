; =========================
; Snap / UnSnap / Grid-Navigation
; =========================


; Bewegt ein Fenster in die Leaf-Area, haengt es an und setzt Highlight.
SnapToLeaf(hwnd, mon, leafId) {
    r := GetLeafRectPx(mon, leafId)
    DebugLog(Format("SnapToLeaf hwnd={}, mon={}, leaf={}, rect=({}, {}, {}, {})", hwnd, mon, leafId, r.L, r.T, r.R, r.B))
    MoveWindow(hwnd, r.L, r.T, r.R - r.L, r.B - r.T)
    LeafAttachWindow(hwnd, mon, leafId)
    ApplyLeafHighlight(mon, leafId)
}

; Snappt ein Fenster anhand eines Kontextes {mon,leaf}.
MoveWindowIntoLeaf(hwnd, ctx) {
    if (!ctx || !ctx.mon || !ctx.leaf)
        return
    EnsureHistory(hwnd)
    SnapToLeaf(hwnd, ctx.mon, ctx.leaf)
}

; Liefert die SnapArea zur sichtbaren Overlay-Nummer (Alt+Shift+O).
GetNumberedSnapArea(areaNo) {
    if (areaNo < 1)
        return 0
    idx := 1
    count := MonitorGetCount()
    Loop count {
        mon := A_Index
        Layout_Ensure(mon)
        for leafId in Layout_LeafOrder(mon) {
            if (idx = areaNo)
                return { mon:mon, leaf:leafId }
            idx += 1
        }
    }
    return 0
}

; Verschiebt das aktive Fenster in die SnapArea mit der sichtbaren Overlay-Nummer.
SnapActiveWindowToNumberedArea(areaNo) {
    win := GetActiveWindow()
    if (!win)
        return
    target := GetNumberedSnapArea(areaNo)
    if (!target) {
        ShowTrayTip(Format("Snap-Area {} nicht vorhanden", areaNo), 1200)
        LogInfo(Format("SnapActiveWindowToNumberedArea: area {} not found", areaNo))
        return
    }
    MoveWindowIntoLeaf(win.hwnd, target)
    LogInfo(Format("SnapActiveWindowToNumberedArea: hwnd={} -> area {}, mon={}, leaf={}", win.hwnd, areaNo, target.mon, target.leaf))
}

; Merkt die aktuelle Fensterposition zur spaeteren Wiederherstellung.
EnsureHistory(hwnd) {
    global WinHistory
    if (WinHistory.Has(hwnd))
        return
    try {
        WinGetPos &x, &y, &w, &h, "ahk_id " hwnd
    } catch {
        return
    }
    WinHistory[hwnd] := { x:x, y:y, w:w, h:h }
}

; Stellt die gemerkte Ursprungsposition wieder her und entfernt Zuordnung.
UnSnapWindow(hwnd) {
    global WinHistory, LastDir
    if (WinHistory.Has(hwnd) && DllCall("IsWindow", "ptr", hwnd) && WinExist("ahk_id " hwnd)) {
        prev := WinHistory[hwnd]
        if (MoveWindow(hwnd, prev.x, prev.y, prev.w, prev.h)) {
            WinHistory.Delete(hwnd)
            if (LastDir.Has(hwnd))
                LastDir.Delete(hwnd)
            LeafDetachWindow(hwnd, true)
        }
    }
}

; >>> GridMove mit Auto-Split & "erstem Snap"
; Verschiebt das aktive Fenster zur Nachbar-Leaf (Auto-Split/Monitorwechsel inkl.).
GridMove(dir) {
    global WinToLeaf, LastDir, Layouts
    LogInfo(Format("GridMove: dir={}", dir))
    win := GetActiveWindow()
    if (!win)
        return
    hwnd := win.hwnd
    monInfo := GetMonitorIndexAndArea(hwnd)
    mon := monInfo.index
    Layout_Ensure(mon)

    root := Layouts[mon].root
    cx := win.x + win.w/2
    cy := win.y + win.h/2

    ; --- Fenster noch nicht gesnappt ---
    if (!WinToLeaf.Has(hwnd)) {
        EnsureHistory(hwnd)

        ; Root ggf. automatisch splitten (damit Win+â†/->/â†‘/â†“ sofort snappen)
        if (Layout_IsLeaf(mon, root)) {
            if (dir = "left" || dir = "right")
                Layout_SplitLeaf(mon, root, "v"), LogInfo(Format("GridMove: autosplit root v for mon={} (first snap)", mon))
            else if (dir = "up" || dir = "down")
                Layout_SplitLeaf(mon, root, "h"), LogInfo(Format("GridMove: autosplit root h for mon={} (first snap)", mon))
        }

        target := PickLeafForUnsapped(mon, dir, cx, cy)
        SnapToLeaf(hwnd, mon, target)
        LogInfo(Format("GridMove: snapped hwnd={} to mon={}, leaf={}", hwnd, mon, target))

        SetLastDirection(hwnd, dir)
        return
    }

    ; --- Fenster ist gesnappt -> Nachbar suchen ---
    curLeaf := WinToLeaf[hwnd].leaf
    next := FindNeighborLeaf(mon, curLeaf, dir)
    if (next) {
        SnapToLeaf(hwnd, mon, next)
        LogInfo(Format("GridMove: moved hwnd={} to neighbor leaf {}", hwnd, next))
        SetLastDirection(hwnd, dir)
        return
    }

    ; --- Kein Nachbar-Leaf -> versuche Nachbar-Monitor ---
    nextMon := FindNeighborMonitor(mon, dir)
    if (!nextMon)
        return

    Layout_Ensure(nextMon)
    ; Ziel muss ein echtes Leaf sein: der Root ist bei geteiltem Layout ein
    ; Split-Knoten und wuerde den ganzen Monitor abdecken. Ohne gueltige
    ; Auswahl das Leaf an der Eintrittskante nehmen (z.B. nach rechts -> linkes Leaf).
    nextLeaf := GetSelectedLeaf(nextMon)
    if (!nextLeaf || !Layout_IsLeaf(nextMon, nextLeaf))
        nextLeaf := PickLeafForUnsapped(nextMon, OppositeDir(dir), cx, cy)

    ; Fenster physisch auf den nächsten Monitor verschieben
    r := GetLeafRect(nextMon, nextLeaf)
    MoveWindow(hwnd, r.L, r.T, r.R - r.L, r.B - r.T)
    LeafDetachWindow(hwnd, true)
    LeafAttachWindow(hwnd, nextMon, nextLeaf)
    ApplyLeafHighlight(nextMon, nextLeaf)
    SetLastDirection(hwnd, dir)
    LogInfo(Format("GridMove: moved hwnd={} to neighbor monitor {}, leaf {}", hwnd, nextMon, nextLeaf))
}

; Für "erstes Snap" (wenn noch nicht gesnappt): passende Leaf in Richtung wählen
; Waehlt fuer ein noch ungesnapptes Fenster das Ziel-Leaf in Richtung dir.
PickLeafForUnsapped(mon, dir, cx, cy) {
    Layout_Ensure(mon)
    rects := Layout_AllLeafRects(mon)
    cands := []
    for id, r in rects {
        rr := ToPixelRect(mon, r) ; sicher in Pixel vergleichen
        if (dir = "left" || dir = "right") {
            if (cy >= rr.T && cy < rr.B)
                cands.Push({id:id, r:rr})
        } else {
            if (cx >= rr.L && cx < rr.R)
                cands.Push({id:id, r:rr})
        }
    }
    if (cands.Length = 0) {
        for id, r in rects
            cands.Push({id:id, r:ToPixelRect(mon, r)})
    }
    if (cands.Length = 0)
        return Layouts[mon].root

    bestId := cands[1].id
    if (dir = "left") {
        bestX := 10**9
        for o in cands
            if (o.r.L < bestX)
                bestX := o.r.L, bestId := o.id
    } else if (dir = "right") {
        bestX := -10**9
        for o in cands
            if (o.r.R > bestX)
                bestX := o.r.R, bestId := o.id
    } else if (dir = "up") {
        bestY := 10**9
        for o in cands
            if (o.r.T < bestY)
                bestY := o.r.T, bestId := o.id
    } else if (dir = "down") {
        bestY := -10**9
        for o in cands
            if (o.r.B > bestY)
                bestY := o.r.B, bestId := o.id
    }
    return bestId
}

; =========================
; Splitten & Grenze justieren
; =========================
; Teilt die aktuelle Leaf-Area in der angegebenen Orientierung ("v"/"h").
SplitCurrentLeaf(orient) {
    global WinToLeaf, Layouts, LastDir
    ; orient = "v" (links/rechts) oder "h" (oben/unten)
    win := GetActiveWindow()
    if (!win)
        return
    hwnd := win.hwnd
    monInfo := GetMonitorIndexAndArea(hwnd)
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    mon := ctx.mon ? ctx.mon : monInfo.index
    Layout_Ensure(mon)

    leaf := ctx.leaf
    if (!leaf && WinToLeaf.Has(hwnd) && WinToLeaf[hwnd].mon = mon)
        leaf := WinToLeaf[hwnd].leaf
    if (!leaf) {
        EnsureHistory(hwnd)
        if (mon = monInfo.index) {
            cx := win.x + win.w/2, cy := win.y + win.h/2
            leaf := Layout_FindLeafAtPoint(mon, cx, cy)
        } else {
            leaf := Layout_ResolveLeaf(mon)
        }
    }

    nBefore := Layout_Node(mon, leaf)
    if (!nBefore) {
        leaf := Layout_ResolveLeaf(mon)
        nBefore := Layout_Node(mon, leaf)
        if (!nBefore)
            return
    }
    if (nBefore.split != "")
        return
    ; Prüfen, ob die zu teilende SnapArea leer ist, damit wir nach dem Split
    ; kein Fenster automatisch hinein verschieben.
    wasEmpty := true
    prevWindows := []
    if (Layout_IsLeaf(mon, leaf)) {
        wasEmpty := !LeafHasWindows(mon, leaf)
        if (!wasEmpty) {
            prevWindows := LeafGetOrderedList(mon, leaf).Clone()
        }
    }
    DebugLog(Format("SplitCurrentLeaf mon={}, leaf={}, orient={}, wasEmpty={}", mon, leaf, orient, wasEmpty))
    Layout_SplitLeaf(mon, leaf, orient)

    nAfter := Layout_Node(mon, leaf)   ; nun interner Knoten
    if (!nAfter)
        return
    leftOrTop := nAfter.a
    rightOrBottom := nAfter.b
    if (wasEmpty) {
        SelectLeaf(mon, leftOrTop, "manual")
    } else {
        ; Die uebrigen Fenster bleiben in der alten (linken/oberen) Area ...
        rMove := GetLeafRectPx(mon, leftOrTop)
        for w in prevWindows {
            if (w = hwnd)
                continue
            try {
                if (DllCall("IsWindow", "ptr", w) && WinExist("ahk_id " w)) {
                    EnsureHistory(w)
                    MoveWindow(w, rMove.L, rMove.T, rMove.R - rMove.L, rMove.B - rMove.T)
                    LeafAttachWindow(w, mon, leftOrTop, false)
                }
            }
            catch Error as e {
                LogException(e, "SplitCurrentLeaf: moving window into left/top failed")
            }
        }
        ; ... das aktive Fenster wandert in die neue (rechte/untere) Area.
        SelectLeaf(mon, rightOrBottom, "manual")
        SnapToLeaf(hwnd, mon, rightOrBottom)
        LastDir[hwnd] := (orient = "v") ? "right" : "bottom"
    }

    try {
        WindowPills_Invalidate()
    }
    catch Error as e {
        LogException(e, "SplitCurrentLeaf: WindowPills_Invalidate failed")
    }
}

; Justiert die Teilungsgrenze der passenden Split-Gruppe um SplitStep.
AdjustBoundaryForActive(whichArrow) {
    global SplitStep, Layouts
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon || !ctx.leaf)
        return
    mon := ctx.mon
    leaf := ctx.leaf

    ; Achse ermitteln und bevorzugte Nachbar-Richtung bestimmen
    axis := (whichArrow="Left" || whichArrow="Right") ? "v" : "h"
    ; Spezialwunsch: bei Links/Rechts immer die rechte Grenze der aktiven Area bewegen.
    if (axis = "v") {
        prefer := "right"
        fallback := "left"
    } else {
        prefer := (whichArrow = "Down") ? "down" : "up"
        fallback := (prefer = "down") ? "up" : "down"
    }

    ; Bevorzugten Nachbarn entlang der Achse suchen (sonst Fallback)
    neighbor := FindNeighborLeaf(mon, leaf, prefer)
    if (!neighbor)
        neighbor := FindNeighborLeaf(mon, leaf, fallback)

    parent := 0
    if (neighbor) {
        ; Exakte Trenn-Grenze zwischen leaf und (rechten) Nachbarn finden
        try {
            parent := Layout_FindAxisSplitBetweenLeaves(mon, leaf, neighbor, axis)
        }
        catch Error as e {
            parent := 0
            LogError("AdjustBoundaryForActive: find split between leaves failed")
        }
    }

    if (parent = 0) {
        ; Fallback: wie bisher naechsten Eltern mit gleicher Achse nehmen
        nodeId := leaf
        while true {
            n := Layouts[mon].nodes[nodeId]
            if (n.parent = 0)
                break
            p2 := Layouts[mon].nodes[n.parent]
            if ((axis="v" && p2.split="v") || (axis="h" && p2.split="h")) {
                parent := n.parent
                break
            }
            nodeId := n.parent
        }
        if (parent = 0)
            return
    }

    if (axis = "v" && neighbor) {
        ; Bewege IMMER die rechte Grenze der aktiven Area. Dazu muss ggf. die linke
        ; interne Grenze kompensiert werden, damit die linke Nachbar-Area unverändert bleibt.
        ; Finde zusätzlich den linken Vertikal-Split der aktiven Area (erstes 'v' mit leaf auf Seite B).
        leftSplit := 0
        nodeId := leaf
        while true {
            n := Layouts[mon].nodes[nodeId]
            if (n.parent = 0)
                break
            pid := n.parent
            pscan := Layouts[mon].nodes[pid]
            if (pscan.split = "v") {
                if (!IsDescendant(mon, leaf, pscan.a)) { ; leaf liegt auf rechter Seite -> linke Grenze
                    leftSplit := pid
                    break
                }
            }
            nodeId := pid
        }

        rightSplit := parent  ; Grenze zur rechten Nachbar-Area
        ; Prüfen, ob parent die Grenze zur RECHTEN Seite ist (leaf links, neighbor rechts)
        sideCheck := Layouts[mon].nodes[rightSplit]
        if (!(IsDescendant(mon, leaf, sideCheck.a) && (!IsDescendant(mon, neighbor, sideCheck.a)))) {
            ; neighbor liegt nicht rechts -> kein Spezialpfad
        } else {
        pR := Layouts[mon].nodes[rightSplit]
        oldR := pR.frac
        d := (whichArrow = "Right") ? +SplitStep : -SplitStep
        targetR := ClampFrac(oldR + d)
        eff := targetR - oldR
        if (eff = 0)
        {
            return
        }
        pR.frac := targetR
        Layouts[mon].nodes[rightSplit] := pR

        if (leftSplit) {
            pL := Layouts[mon].nodes[leftSplit]
            oldL := pL.frac
            if (targetR > 0) {
                newL := oldL * oldR / targetR
                pL.frac := ClampFrac(newL)
                Layouts[mon].nodes[leftSplit] := pL
            }
            ReapplySubtree(mon, leftSplit)
        }
        ReapplySubtree(mon, rightSplit)
        Layout_SaveAll()
        return
        }
    }

    ; Standardpfad (h-Achse oder kein rechter Nachbar): altes Verhalten
    p := Layouts[mon].nodes[parent]
    leafOnA := IsDescendant(mon, leaf, p.a)
    step := SplitStep
    if (axis = "v") {
        s := (whichArrow = "Right") ? +step : -step
        p.frac += leafOnA ? s : -s
    } else {
        s := (whichArrow = "Down") ? +step : -step
        p.frac += leafOnA ? s : -s
    }
    p.frac := ClampFrac(p.frac)
    Layouts[mon].nodes[parent] := p
    ReapplySubtree(mon, parent)
    Layout_SaveAll()
}

; Wechselt die Auswahl zur benachbarten Leaf-Area (optional mit Aktivierung).
SwitchSnapArea(dir) {
    global Layouts
    activateSwitch := StateGet("ActivateOnAreaSwitch", true)
    LogInfo(Format("SwitchSnapArea: dir={} (activateOnSwitch={})", dir, activateSwitch))
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon)
        return
    Layout_Ensure(ctx.mon)
    if (!ctx.leaf) {
        sel := GetSelectedLeaf(ctx.mon)
        if (sel && Layout_IsLeaf(ctx.mon, sel)) {
            ctx.leaf := sel
        } else {
            Layout_SelectFirstLeaf(ctx.mon)
            ctx.leaf := GetSelectedLeaf(ctx.mon)
        }
    }
    if (!ctx.leaf)
        return
    neighbor := FindNeighborLeaf(ctx.mon, ctx.leaf, dir)
    if (neighbor) {
        SelectLeaf(ctx.mon, neighbor, "manual")
        target := LeafGetTopWindow(ctx.mon, neighbor)
        if (activateSwitch && target)
            WinActivate "ahk_id " target
        else
            FlashLeafOutline(ctx.mon, neighbor)
        SwitchSnapArea_RefreshPills()
        return
    }
    nextMon := FindNeighborMonitor(ctx.mon, dir)
    if (!nextMon)
        return
    Layout_Ensure(nextMon)
    leaf := GetSelectedLeaf(nextMon)
    if (!leaf || !Layout_IsLeaf(nextMon, leaf)) {
        Layout_SelectFirstLeaf(nextMon)
        leaf := GetSelectedLeaf(nextMon)
    }
    SelectLeaf(nextMon, leaf, "manual")
    target := LeafGetTopWindow(nextMon, leaf)
    if (activateSwitch && target)
        WinActivate "ahk_id " target
    else
        FlashLeafOutline(nextMon, leaf)
    SwitchSnapArea_RefreshPills()
}

; Pill-Rahmen sofort und nochmals nach dem Fokuswechsel nachziehen: SelectLeaf
; invalidiert nur bei geaenderter Auswahl und laeuft vor WinActivate.
SwitchSnapArea_RefreshPills() {
    try {
        WindowPills_Invalidate()
        SetTimer(WindowPills_Invalidate, -120)
    }
    catch Error as e {
        LogException(e, "SwitchSnapArea_RefreshPills: WindowPills_Invalidate failed")
    }
}

; Findet den naechsten Monitor in Bewegungsrichtung.
FindNeighborMonitor(mon, dir) {
    cur := GetMonitorWork(mon)
    curCX := (cur.left + cur.right) / 2
    curCY := (cur.top + cur.bottom) / 2
    vx := 0, vy := 0
    if (dir = "left")
        vx := -1
    else if (dir = "right")
        vx := 1
    else if (dir = "up")
        vy := -1
    else if (dir = "down")
        vy := 1
    if (vx = 0 && vy = 0)
        return 0
    count := MonitorGetCount()
    best := 0
    bestScore := -1
    bestDist := 10**18
    Loop count {
        idx := A_Index
        if (idx = mon)
            continue
        other := GetMonitorWork(idx)
        ocx := (other.left + other.right) / 2
        ocy := (other.top + other.bottom) / 2
        dx := ocx - curCX
        dy := ocy - curCY
        dist := Sqrt(dx*dx + dy*dy)
        if (dist = 0)
            continue
        proj := (vx * dx + vy * dy) / dist
        if (proj <= 0)
            continue
        if (proj > bestScore || (Abs(proj - bestScore) < 0.0001 && dist < bestDist)) {
            bestScore := proj
            bestDist := dist
            best := idx
        }
    }
    return best
}

; Wechselt das aktive Fenster innerhalb der aktuellen Leaf-Area.
CycleWindowInLeaf(direction) {
    global WinToLeaf
    win := GetActiveWindow()
    if (!win)
        return
    hwnd := win.hwnd
    if (!WinToLeaf.Has(hwnd))
        return
    info := WinToLeaf[hwnd]
    ; Entlang der Pill-Reihenfolge (stabil), nicht entlang der MRU-Liste
    arr := LeafWindowsForIndexAccess(info.mon, info.leaf)
    if (arr.Length <= 1)
        return
    idx := 0
    Loop arr.Length {
        if (arr[A_Index] = hwnd) {
            idx := A_Index
            break
        }
    }
    if (idx = 0)
        return
    if (direction = "next")
        idx := (idx = arr.Length) ? 1 : idx + 1
    else
        idx := (idx = 1) ? arr.Length : idx - 1
    target := arr[idx]
    if (WinExist("ahk_id " target)) {
        WinActivate "ahk_id " target
        try {
            ; Force a fast pills refresh so active-border follows cycle immediately.
            WindowPills_Invalidate()
            SetTimer(WindowPills_Invalidate, -120)
        }
        catch Error as e {
            LogException(e, "CycleWindowInLeaf: WindowPills_Invalidate failed")
        }
    }
    LogInfo(Format("CycleWindowInLeaf: direction={}, activated hwnd={}", direction, target))
}

; Fenster einer Area in Pill-Reihenfolge, ohne per Pill-Blacklist versteckte
; Fenster. Damit entspricht Win+N genau der n-ten sichtbaren Pill.
LeafWindowsForIndexAccess(mon, leafId) {
    out := []
    for hwnd in LeafGetDisplayList(mon, leafId) {
        hClass := "", title := ""
        try hClass := WinGetClass("ahk_id " hwnd)
        try title := WinGetTitle("ahk_id " hwnd)
        if (IsPillBlacklisted(hClass, title))
            continue
        out.Push(hwnd)
    }
    return out
}

; HotIf-Bedingung fuer Win+1..9: true, wenn die aktuelle SnapArea mehr als ein Fenster hat.
; Sonst bleibt der Hotkey inaktiv und Win+Zahl geht wie gewohnt an die Taskleiste.
CurrentLeafHasMultipleWindows() {
    try {
        ctx := ApplyManualNavigation(GetLeafNavigationContext())
        if (!ctx.mon || !ctx.leaf)
            return false
        return LeafGetOrderedList(ctx.mon, ctx.leaf).Length > 1
    }
    catch Error as e {
        LogException(e, "CurrentLeafHasMultipleWindows failed")
        return false
    }
}

; Win+1..9: Aktiviert das n-te Fenster der aktuellen SnapArea (Reihenfolge wie die Pills).
ActivateWindowInLeafByIndex(index) {
    if (index < 1)
        return
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon || !ctx.leaf)
        return
    arr := LeafWindowsForIndexAccess(ctx.mon, ctx.leaf)
    if (index > arr.Length) {
        DebugLog(Format("ActivateWindowInLeafByIndex: index={} > count={} (mon={}, leaf={})", index, arr.Length, ctx.mon, ctx.leaf))
        return
    }
    target := arr[index]
    if (!WinExist("ahk_id " target))
        return
    WinActivate "ahk_id " target
    try {
        WindowPills_Invalidate()
        SetTimer(WindowPills_Invalidate, -120)
    }
    catch Error as e {
        LogException(e, "ActivateWindowInLeafByIndex: WindowPills_Invalidate failed")
    }
    LogInfo(Format("ActivateWindowInLeafByIndex: index={}, activated hwnd={}", index, target))
}

; Entfernt die aktuelle Leaf-Area und promoted das Geschwister (Fenster werden umgezogen).
DeleteCurrentSnapArea() {
    global LeafWindows
    LogInfo("DeleteCurrentSnapArea: invoked")
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon || !ctx.leaf)
        return
    Layout_Ensure(ctx.mon)
    rects := Layout_AllLeafRects(ctx.mon)
    if (rects.Count <= 1)
        return
    node := Layout_Node(ctx.mon, ctx.leaf)
    if (!node)
        return
    if (node.parent = 0)
        return
    parent := Layout_Node(ctx.mon, node.parent)
    if (!parent)
        return
    siblingId := (parent.a = ctx.leaf) ? parent.b : parent.a
    if (siblingId = 0)
        return
    arrCopy := []
    for hwnd in LeafGetOrderedList(ctx.mon, ctx.leaf)
        arrCopy.Push(hwnd)
    promoted := Layout_RemoveLeaf(ctx.mon, ctx.leaf)
    if (!promoted)
        return
    for hwnd in arrCopy {
        if (DllCall("IsWindow", "ptr", hwnd) && WinExist("ahk_id " hwnd))
            SnapToLeaf(hwnd, ctx.mon, siblingId)
    }
    key := LeafKey(ctx.mon, ctx.leaf)
    if (LeafWindows.Has(key))
        LeafWindows.Delete(key)
    ReapplySubtree(ctx.mon, siblingId)
    SelectLeaf(ctx.mon, siblingId, "manual")
    FlashLeafOutline(ctx.mon, siblingId)
    LogInfo(Format("DeleteCurrentSnapArea: removed leaf {}, promoted {}, mon={}", ctx.leaf, siblingId, ctx.mon))
}

; Zeigt alle Snap-Areas auf allen Monitoren kurz als Overlay.
ShowAllSnapAreasHotkey() {
    overlayColor := StateGet("OverlayColor", "Navy")
    overlayDuration := StateGet("OverlayDuration", 1200)
    count := MonitorGetCount()
    Loop count {
        mon := A_Index
        Layout_Ensure(mon)
    }
    arr := []
    labels := []
    areaNo := 1
    Loop count {
        mon := A_Index
        for id in Layout_LeafOrder(mon) {
            r := GetLeafRectPx(mon, id)
            arr.Push(r)
            labels.Push(String(areaNo))
            areaNo += 1
        }
    }
    if (arr.Length)
        ShowRectOverlay(arr, overlayColor, overlayDuration, labels)
}


; Sammelt passende Fenster (Mitte im Zielrechteck) in die aktive Leaf-Area ein.
CollectWindowsInActiveLeaf() {
    global Layouts
    LogInfo("CollectWindowsInActiveLeaf: start")
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon)
        return
    Layout_Ensure(ctx.mon)
    ctx.leaf := Layout_ResolveLeaf(ctx.mon, ctx.leaf)
    if (!ctx.leaf)
        return
    rect := GetLeafRectPx(ctx.mon, ctx.leaf)
    ids := WinGetList()
    collected := 0
    for hwnd in ids {
        if (!IsCollectibleSnapWindow(hwnd))
            continue
        if (!WindowCenterInsideRect(hwnd, rect))
            continue
        EnsureHistory(hwnd)
        SnapToLeaf(hwnd, ctx.mon, ctx.leaf)
        collected += 1
    }
    SelectLeaf(ctx.mon, ctx.leaf, "manual")
    FlashLeafOutline(ctx.mon, ctx.leaf)
    if (collected > 0) {
        top := LeafGetTopWindow(ctx.mon, ctx.leaf)
        if (top)
            WinActivate "ahk_id " top
    }
    LogInfo(Format("CollectWindowsInActiveLeaf: collected {} windows into mon={}, leaf={}", collected, ctx.mon, ctx.leaf))
}

; Sammelt passende Fenster ueber alle Leaf-Areas ein.
; Zuordnung erfolgt ueber die groesste Schnittflaeche Fenster<->Leaf.
CollectWindowsInAllLeaves() {
    LogInfo("CollectWindowsInAllLeaves: start")
    leafRects := []
    monCount := MonitorGetCount()
    Loop monCount {
        mon := A_Index
        Layout_Ensure(mon)
        rects := Layout_AllLeafRects(mon)
        for leafId, _ in rects
            leafRects.Push({ mon:mon, leaf:leafId, rect:GetLeafRectPx(mon, leafId) })
    }
    if (leafRects.Length = 0)
        return

    ids := WinGetList()
    collected := 0
    for hwnd in ids {
        if (!IsCollectibleSnapWindow(hwnd))
            continue
        target := FindBestIntersectingLeafForWindow(hwnd, leafRects)
        if (!target)
            continue
        EnsureHistory(hwnd)
        SnapToLeaf(hwnd, target.mon, target.leaf)
        collected += 1
    }
    LogInfo(Format("CollectWindowsInAllLeaves: collected {} windows across {} leafs", collected, leafRects.Length))
}

; Ermittelt die Leaf mit der groessten Schnittflaeche zum Fenster.
FindBestIntersectingLeafForWindow(hwnd, leafRects) {
    if (!hwnd)
        return 0
    try {
        WinGetPos &x, &y, &w, &h, "ahk_id " hwnd
    } catch {
        return 0
    }
    if (w <= 0 || h <= 0)
        return 0
    winRect := {L:x, T:y, R:x + w, B:y + h}
    best := 0
    bestArea := 0
    for entry in leafRects {
        area := RectIntersectionArea(winRect, entry.rect)
        if (area <= 0)
            continue
        if (area > bestArea) {
            bestArea := area
            best := entry
        }
    }
    return best
}

; Prueft, ob ein Fenster fuer Einsammeln/Snappen geeignet ist (sichtbar, kein Systemfenster).
IsCollectibleSnapWindow(hwnd) {
    static scriptPid := DllCall("GetCurrentProcessId")
    if (!hwnd)
        return false
    if (!DllCall("IsWindow", "ptr", hwnd) || !WinExist("ahk_id " hwnd))
        return false
    try {
        pid := WinGetPID("ahk_id " hwnd)
    } catch {
        pid := 0
    }
    if (pid = scriptPid)
        return false
    try {
        className := WinGetClass("ahk_id " hwnd)
    } catch {
        className := ""
    }
    if (className = "Shell_TrayWnd" || className = "MultitaskingViewFrame" || className = "Progman")
        return false
    try {
        style := WinGetStyle("ahk_id " hwnd)
    } catch {
        style := 0
    }
    WS_VISIBLE := 0x10000000
    if (!(style & WS_VISIBLE))
        return false
    try {
        exStyle := WinGetExStyle("ahk_id " hwnd)
    } catch {
        exStyle := 0
    }
    ; Kriterium "hat einen Taskleisten-Button": keine Tool-Windows, keine owned
    ; Fenster (Dialoge, Popups) ausser mit WS_EX_APPWINDOW.
    WS_EX_TOOLWINDOW := 0x80
    WS_EX_APPWINDOW := 0x40000
    if (exStyle & WS_EX_TOOLWINDOW)
        return false
    if (!(exStyle & WS_EX_APPWINDOW)) {
        owner := 0
        try owner := DllCall("GetWindow", "ptr", hwnd, "uint", 4, "ptr") ; GW_OWNER
        if (owner)
            return false
    }
    ; Rahmenlose Fenster (Tooltips, Splash-Screens, Benachrichtigungen, Overlays)
    WS_CAPTION := 0xC00000
    WS_THICKFRAME := 0x40000
    if (((style & WS_CAPTION) != WS_CAPTION) && !(style & WS_THICKFRAME))
        return false
    ; Von DWM "gecloakte" Fenster (unsichtbare UWP-/Store-App-Huellen)
    if (WinIsCloaked(hwnd))
        return false
    try {
        mm := WinGetMinMax("ahk_id " hwnd)
    } catch {
        mm := 0
    }
    if (mm = -1)
        return false
    return true
}

; Prueft, ob die Fenstermitte innerhalb des Rechtecks liegt.
WindowCenterInsideRect(hwnd, rect) {
    if (!hwnd)
        return false
    try {
        WinGetPos &x, &y, &w, &h, "ahk_id " hwnd
    } catch {
        return false
    }
    if (w <= 0 || h <= 0)
        return false
    cx := x + (w / 2)
    cy := y + (h / 2)
    return (cx >= rect.L && cx <= rect.R && cy >= rect.T && cy <= rect.B)
}

; Liefert die Schnittflaeche zweier Rechtecke in Pixeln.
RectIntersectionArea(a, b) {
    L := Max(a.L, b.L)
    T := Max(a.T, b.T)
    R := Min(a.R, b.R)
    B := Min(a.B, b.B)
    w := R - L
    h := B - T
    if (w <= 0 || h <= 0)
        return 0
    return w * h
}

; Speichert die letzte Navigationsrichtung fuer das Fenster.
SetLastDirection(hwnd, dir) {
    global LastDir
    if (dir = "left" || dir = "right")
        LastDir[hwnd] := dir
    else if (dir = "up")
        LastDir[hwnd] := "top"
    else if (dir = "down")
        LastDir[hwnd] := "bottom"
}

; Expand current window to span its leaf and its neighbor in the given direction (simple version)
; Erweitert das aktuelle Fenster ueber die Nachbar-Leaf in Richtung dir.
ExpandWindowAcrossNeighbor(dir) {
    ExpandOrReduceWindow(dir)
}

; Enhanced expansion with state and reduction support
global ExpandedWindows := Map() ; hwnd -> { mon, baseLeaf, dir, neighbor, attached }

; Beendet den Expand-Status eines Fensters (z.B. weil es neu gesnappt wurde).
ExpandedWindows_Forget(hwnd) {
    global ExpandedWindows
    if (ExpandedWindows.Has(hwnd))
        ExpandedWindows.Delete(hwnd)
}

; Vergisst alle pro-Fenster-Zustaende eines geschlossenen Fensters. Windows
; recycelt HWNDs, sonst erbt ein neues Fenster fremde Restore-Positionen.
Window_ForgetState(hwnd) {
    global WinHistory, LastDir, ExpandedWindows, MaximizeRestoreState, MonitorsDisplaced, MonitorsPendingOrphans
    for m in [WinHistory, LastDir, ExpandedWindows, MaximizeRestoreState, MonitorsDisplaced, MonitorsPendingOrphans] {
        try {
            if (m.Has(hwnd))
                m.Delete(hwnd)
        }
    }
}

; Liefert die Gegenrichtung zu dir.
OppositeDir(dir) {
    if (dir = "left")
        return "right"
    if (dir = "right")
        return "left"
    if (dir = "up")
        return "down"
    if (dir = "down")
        return "up"
    return ""
}

; Expandiert oder reduziert das Fenster (Toggle) basierend auf dem Zustand.
ExpandOrReduceWindow(dir) {
    global WinToLeaf, Layouts, ExpandedWindows
    win := GetActiveWindow()
    if (!win)
        return
    hwnd := win.hwnd
    monInfo := GetMonitorIndexAndArea(hwnd)
    mon := monInfo.index
    Layout_Ensure(mon)

    ; If already expanded and requested dir is opposite -> reduce
    if (ExpandedWindows.Has(hwnd)) {
        st := ExpandedWindows[hwnd]
        if (st.mon != mon) {
            ExpandedWindows_Forget(hwnd)
        } else if (OppositeDir(dir) = st.dir) {
            if (st.attached) {
                SnapToLeaf(hwnd, st.mon, st.baseLeaf)
            } else {
                r := GetLeafRectPx(st.mon, st.baseLeaf)
                EnsureHistory(hwnd)
                MoveWindow(hwnd, r.L, r.T, r.R - r.L, r.B - r.T)
            try {
                ApplyLeafHighlight(st.mon, st.baseLeaf)
            }
            catch Error as e {
                LogError("ExpandOrReduceWindow: ApplyLeafHighlight failed (reduce)")
            }
            }
            ExpandedWindows_Forget(hwnd)
            LogInfo(Format("ExpandOrReduceWindow: reduced hwnd={} back to leaf {}", hwnd, st.baseLeaf))
            return
        }
    }

    baseLeaf := 0
    attached := false
    if (WinToLeaf.Has(hwnd) && WinToLeaf[hwnd].mon = mon) {
        baseLeaf := WinToLeaf[hwnd].leaf
        attached := true
    }
    if (!baseLeaf) {
        cx := win.x + win.w/2
        cy := win.y + win.h/2
        baseLeaf := Layout_FindLeafAtPoint(mon, cx, cy)
    }
    baseLeaf := Layout_ResolveLeaf(mon, baseLeaf)
    if (!baseLeaf)
        return

    neighbor := FindNeighborLeaf(mon, baseLeaf, dir)
    if (!neighbor)
        return

    rA := Layout_NodeRect(mon, baseLeaf)
    rB := Layout_NodeRect(mon, neighbor)
    combined := { L:Min(rA.L, rB.L), T:Min(rA.T, rB.T), R:Max(rA.R, rB.R), B:Max(rA.B, rB.B) }
    combined := ApplySnapGap(combined)
    ; Apply reserved top for pills if enabled (use max of both leaves)
    try {
        global WindowPillsEnabled, WindowPillsReserve, WindowPillsReserveAllLeaves, WindowPillsReserveDefaultPx
        if (IsSet(WindowPillsEnabled) && WindowPillsEnabled) {
            keyA := mon ":" baseLeaf
            keyB := mon ":" neighbor
            resA := (IsSet(WindowPillsReserve) && WindowPillsReserve.Has(keyA)) ? WindowPillsReserve[keyA]
                    : ((IsSet(WindowPillsReserveAllLeaves) && WindowPillsReserveAllLeaves) ? WindowPillsReserveDefaultPx : 0)
            resB := (IsSet(WindowPillsReserve) && WindowPillsReserve.Has(keyB)) ? WindowPillsReserve[keyB]
                    : ((IsSet(WindowPillsReserveAllLeaves) && WindowPillsReserveAllLeaves) ? WindowPillsReserveDefaultPx : 0)
            res := Max(resA, resB)
            if (res > 0) {
                combined.T += Round(res)
                if (combined.B <= combined.T)
                    combined.B := combined.T + 1
            }
        }
    }
    catch Error as e {
        LogError("ExpandOrReduceWindow: pills reserve apply failed")
    }

    EnsureHistory(hwnd)
    MoveWindow(hwnd, combined.L, combined.T, combined.R - combined.L, combined.B - combined.T)
    try {
        ApplyLeafHighlight(mon, baseLeaf)
    }
    catch Error as e {
        LogError("ExpandOrReduceWindow: ApplyLeafHighlight failed")
    }
    ExpandedWindows[hwnd] := { mon:mon, baseLeaf:baseLeaf, dir:dir, neighbor:neighbor, attached:attached }
    LogInfo(Format("ExpandOrReduceWindow: hwnd={}, mon={}, base leaf {} + neighbor {} (dir={})", hwnd, mon, baseLeaf, neighbor, dir))
}
