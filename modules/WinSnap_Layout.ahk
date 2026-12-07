; =========================
; Layout (Grid) – Baum pro Monitor
; =========================
; Initialisiert die Layout-Struktur fuer den Monitor, falls noetig.
Layout_Ensure(mon) {
    global Layouts
    needsReset := false
    if (!Layouts.Has(mon)) {
        ; Keine Layouts fuer nicht (mehr) vorhandene Monitore anlegen: sie wuerden
        ; ueber den GetMonitorWork-Fallback auf Monitor 1 gerendert und dort mit
        ; dessen echtem Layout kollidieren.
        if (!Monitors_IsValid(mon)) {
            LogWarn(Format("Layout_Ensure: monitor {} not connected -> no layout created", mon))
            return
        }
        needsReset := true
    } else {
        layout := Layouts[mon]
        if (!layout.HasOwnProp("nodes") || !IsObject(layout.nodes))
            needsReset := true
        else if (!layout.nodes.Has(layout.root))
            needsReset := true
    }
    if (!needsReset)
        return
    nodes := Map()
    nodes[1] := { id:1, parent:0, split:"", frac:0.5, a:0, b:0 }  ; root unsplittet
    Layouts[mon] := { root:1, next:2, nodes:nodes, preset:"" }
    Layout_SaveAll()
    LogInfo(Format("Layout_Ensure: initialized layout for monitor {}", mon))
}

; Liefert den Knoteneintrag (Map) fuer id auf dem Monitor.
Layout_Node(mon, id) {
    global Layouts
    Layout_Ensure(mon)
    if (!Layouts.Has(mon))
        return 0
    nodes := Layouts[mon].nodes
    return nodes.Has(id) ? nodes[id] : 0
}

; Prueft, ob der Knoten ein Leaf (keine weitere Teilung) ist.
Layout_IsLeaf(mon, id) {
    global Layouts
    Layout_Ensure(mon)
    if (!Layouts.Has(mon))
        return false
    nodes := Layouts[mon].nodes
    if (!nodes.Has(id))
        return false
    n := nodes[id]
    return (n.split = "")
}

; Teilt ein Leaf in zwei Kinder (orient = "v" oder "h").
Layout_SplitLeaf(mon, leafId, orient) {
    global Layouts
    Layout_Ensure(mon)
    n := Layouts[mon].nodes[leafId]
    if (n.split != "")
        return
    LogInfo(Format("Layout_SplitLeaf: mon={}, leaf={}, orient={} -> split", mon, leafId, orient))
    idA := Layouts[mon].next
    idB := idA + 1
    Layouts[mon].next := idB + 1
    Layouts[mon].nodes[idA] := { id:idA, parent:leafId, split:"", frac:0.5, a:0, b:0 }
    Layouts[mon].nodes[idB] := { id:idB, parent:leafId, split:"", frac:0.5, a:0, b:0 }
    n.split := (orient = "v") ? "v" : "h"
    n.frac  := 0.5
    n.a := idA
    n.b := idB
    Layouts[mon].preset := ""   ; Struktur geaendert -> kein Standard-Preset mehr
    Layout_SaveAll()
}

; Berechnet das Rechteck eines Knotens anhand des Split-Baums.
Layout_NodeRect(mon, nodeId) {
    global Layouts
    Layout_Ensure(mon)
    monInfo := GetMonitorWork(mon)
    rect := { L:monInfo.left, T:monInfo.top, R:monInfo.right, B:monInfo.bottom }
    if (!Layouts.Has(mon))
        return rect
    nodes := Layouts[mon].nodes
    if (!nodes.Has(nodeId))
        nodeId := Layouts[mon].root
    if (!nodes.Has(nodeId))
        return rect

    path := []
    cur := nodeId
    rootId := Layouts[mon].root
    while (cur != rootId) {
        if (!nodes.Has(cur))
            break
        parent := nodes[cur].parent
        if (parent = 0 || !nodes.Has(parent))
            break
        path.InsertAt(1, { parent: parent, child: cur })
        cur := parent
    }

    for step in path {
        p := nodes[step.parent]
        if (p.split = "v") {
            midX := rect.L + Round((rect.R - rect.L) * p.frac)
            rect := (step.child = p.a)
                ? { L:rect.L, T:rect.T, R:midX, B:rect.B }
                : { L:midX, T:rect.T, R:rect.R, B:rect.B }
        } else if (p.split = "h") {
            midY := rect.T + Round((rect.B - rect.T) * p.frac)
            rect := (step.child = p.a)
                ? { L:rect.L, T:rect.T, R:rect.R, B:midY }
                : { L:rect.L, T:midY, R:rect.R, B:rect.B }
        }
    }
    return rect
}

; Wendet den globalen Abstand (SnapGap) auf ein Rechteck an.
ApplySnapGap(rect) {
    global SnapGap
    gap := Max(0, SnapGap)
    if (gap <= 0)
        return rect
    leftGap := Floor(gap / 2)
    rightGap := gap - leftGap
    topGap := leftGap
    bottomGap := rightGap
    rect.L += leftGap
    rect.T += topGap
    rect.R -= rightGap
    rect.B -= bottomGap
    if (rect.R <= rect.L)
        rect.R := rect.L + 1
    if (rect.B <= rect.T)
        rect.B := rect.T + 1
    return rect
}

; Liefert das Leaf-Rechteck inkl. SnapGap und optionalem oberen Reservebereich
; für Fenster-Pills (wenn aktiviert).
GetLeafRect(mon, leafId) {
    rect := Layout_NodeRect(mon, leafId)
    rect := ApplySnapGap(rect)
    ; Reserve oberhalb der Area einziehen, wenn Pills aktiv sind
    try {
        global WindowPillsEnabled, WindowPillsReserve, WindowPillsReserveAllLeaves, WindowPillsReserveDefaultPx
        if (IsSet(WindowPillsEnabled) && WindowPillsEnabled) {
            res := 0
            key := mon ":" leafId
            if (IsSet(WindowPillsReserve) && (WindowPillsReserve is Map) && WindowPillsReserve.Has(key))
                res := WindowPillsReserve[key]
            else if (IsSet(WindowPillsReserveAllLeaves) && WindowPillsReserveAllLeaves && IsSet(WindowPillsReserveDefaultPx))
                res := WindowPillsReserveDefaultPx
            if (res > 0) {
                rect.T += Round(res)
                if (rect.B <= rect.T)
                    rect.B := rect.T + 1
            }
        }
    }
    catch Error as e {
        LogError("GetLeafRect: failed to apply pills top reserve")
    }
    return rect
}

; Liefert eine Map aller Leaf-Rechtecke des Monitors.
Layout_AllLeafRects(mon) {
    global Layouts
    Layout_Ensure(mon)
    if (!Layouts.Has(mon))
        return Map()
    out := Map()
    for id, n in Layouts[mon].nodes {
        if (n.split = "")
            out[id] := Layout_NodeRect(mon, id)
    }
    return out
}

; Findet das Leaf, das den Punkt (x,y) enthaelt.
Layout_FindLeafAtPoint(mon, x, y) {
    global Layouts
    Layout_Ensure(mon)
    if (!Layouts.Has(mon))
        return 0
    rect := GetMonitorWork(mon)
    nodes := Layouts[mon].nodes
    rootId := Layouts[mon].root
    if (!nodes.Has(rootId))
        return 0
    id := rootId
    loop {
        if (!nodes.Has(id))
            return rootId
        n := nodes[id]
        if (n.split = "")
            return id
        if (n.split = "v") {
            midX := rect.left + Round((rect.right - rect.left) * n.frac)
            if (x < midX) {
                id := n.a ? n.a : rootId
                rect := { left:rect.left, top:rect.top, right:midX, bottom:rect.bottom }
            } else {
                id := n.b ? n.b : rootId
                rect := { left:midX, top:rect.top, right:rect.right, bottom:rect.bottom }
            }
        } else {
            midY := rect.top + Round((rect.bottom - rect.top) * n.frac)
            if (y < midY) {
                id := n.a ? n.a : rootId
                rect := { left:rect.left, top:rect.top, right:rect.right, bottom:midY }
            } else {
                id := n.b ? n.b : rootId
                rect := { left:rect.left, top:midY, right:rect.right, bottom:rect.bottom }
            }
        }
    }
}

; Entfernt ein Leaf und promoted das Geschwister; gibt dessen Id zurueck.
Layout_RemoveLeaf(mon, leafId) {
    global Layouts
    Layout_Ensure(mon)
    nodes := Layouts[mon].nodes
    if (!nodes.Has(leafId))
        return 0
    LogInfo(Format("Layout_RemoveLeaf: mon={}, leaf={} -> remove", mon, leafId))
    leaf := nodes[leafId]
    if (leaf.parent = 0)
        return 0
    Layouts[mon].preset := ""   ; Struktur geaendert -> kein Standard-Preset mehr
    parentId := leaf.parent
    parent := nodes[parentId]
    siblingId := (parent.a = leafId) ? parent.b : parent.a
    sibling := nodes[siblingId]
    grandId := parent.parent

    if (grandId = 0) {
        Layouts[mon].root := siblingId
        sibling.parent := 0
    } else {
        grand := nodes[grandId]
        if (grand.a = parentId)
            grand.a := siblingId
        else if (grand.b = parentId)
            grand.b := siblingId
        nodes[grandId] := grand
        sibling.parent := grandId
    }

    nodes.Delete(leafId)
    nodes.Delete(parentId)
    nodes[siblingId] := sibling
    Layouts[mon].nodes := nodes
    Layout_SaveAll()
    LogInfo(Format("Layout_RemoveLeaf: mon={}, leaf={} -> promoted {}", mon, leafId, siblingId))
    return siblingId
}

; Findet das benachbarte Leaf in der angegebenen Richtung.
FindNeighborLeaf(mon, leafId, dir) {
    rects := Layout_AllLeafRects(mon)
    if (!rects.Has(leafId))
        return 0
    cur := rects[leafId]
    tol := 2
    bestId := 0
    bestScore := -99999
    for id, r in rects {
        if (id = leafId)
            continue
        if (dir = "left" && Abs(r.R - cur.L) <= tol) {
            overlap := Min(r.B, cur.B) - Max(r.T, cur.T)
            if (overlap > 0 && overlap > bestScore)
                bestScore := overlap, bestId := id
        } else if (dir = "right" && Abs(r.L - cur.R) <= tol) {
            overlap := Min(r.B, cur.B) - Max(r.T, cur.T)
            if (overlap > 0 && overlap > bestScore)
                bestScore := overlap, bestId := id
        } else if (dir = "up" && Abs(r.B - cur.T) <= tol) {
            overlap := Min(r.R, cur.R) - Max(r.L, cur.L)
            if (overlap > 0 && overlap > bestScore)
                bestScore := overlap, bestId := id
        } else if (dir = "down" && Abs(r.T - cur.B) <= tol) {
            overlap := Min(r.R, cur.R) - Max(r.L, cur.L)
            if (overlap > 0 && overlap > bestScore)
                bestScore := overlap, bestId := id
        }
    }
    return bestId
}

; Sammelt alle Leaf-Ids unterhalb des Knotens id.
Layout_LeavesUnder(mon, id) {
    global Layouts
    arr := []
    stack := [id]
    while (stack.Length) {
        nid := stack.Pop()
        n := Layouts[mon].nodes[nid]
        if (n.split = "")
            arr.Push(nid)
        else {
            stack.Push(n.a)
            stack.Push(n.b)
        }
    }
    return arr
}

; Liefert Leaf-Ids in Baumreihenfolge (a vor b). Nur Leaves werden nummeriert.
Layout_LeafOrder(mon, nodeId := 0) {
    global Layouts
    Layout_Ensure(mon)
    out := []
    if (!Layouts.Has(mon))
        return out
    if (!nodeId)
        nodeId := Layouts[mon].root
    visited := Map()
    Layout_CollectLeavesInOrder(mon, nodeId, out, visited)
    return out
}

; Liefert garantiert ein echtes Leaf des Monitors (nie einen Split-Knoten):
; leafId, falls gueltig, sonst das ausgewaehlte Leaf, sonst das erste Leaf.
; Ersetzt den frueheren Fallback auf den Root, der bei geteiltem Layout den
; ganzen Monitor abdeckt. 0 nur, wenn der Monitor kein Layout hat.
Layout_ResolveLeaf(mon, leafId := 0) {
    Layout_Ensure(mon)
    if (leafId && Layout_IsLeaf(mon, leafId))
        return leafId
    sel := GetSelectedLeaf(mon)
    if (sel && Layout_IsLeaf(mon, sel))
        return sel
    order := Layout_LeafOrder(mon)
    return order.Length ? order[1] : 0
}

; Rekursiver Helfer fuer Layout_LeafOrder().
Layout_CollectLeavesInOrder(mon, nodeId, out, visited) {
    global Layouts
    if (!Layouts.Has(mon))
        return
    nodes := Layouts[mon].nodes
    if (!nodes.Has(nodeId) || visited.Has(nodeId))
        return
    visited[nodeId] := true
    n := nodes[nodeId]
    if (n.split = "") {
        out.Push(nodeId)
        return
    }
    if (n.a)
        Layout_CollectLeavesInOrder(mon, n.a, out, visited)
    if (n.b)
        Layout_CollectLeavesInOrder(mon, n.b, out, visited)
}

; Prueft, ob needle ein Nachfahre von rootId ist.
IsDescendant(mon, needle, rootId) {
    global Layouts
    stack := [rootId]
    while (stack.Length) {
        id := stack.Pop()
        if (id = needle)
            return true
        n := Layouts[mon].nodes[id]
        if (n.split != "") {
            stack.Push(n.a)
            stack.Push(n.b)
        }
    }
    return false
}

; Findet den naechsten Vorfahren (Split-Knoten mit Achse axis), dessen andere
; Seite den zweiten Leaf enthaelt. Trennt also exakt die Grenze zwischen leafA
; und leafB entlang der Achse.
Layout_FindAxisSplitBetweenLeaves(mon, leafA, leafB, axis) {
    global Layouts
    Layout_Ensure(mon)
    nodes := Layouts[mon].nodes
    if (!nodes.Has(leafA) || !nodes.Has(leafB))
        return 0
    cur := leafA
    while (true) {
        n := nodes[cur]
        if (n.parent = 0)
            break
        pid := n.parent
        p := nodes[pid]
        if ((axis = "v" && p.split = "v") || (axis = "h" && p.split = "h")) {
            sibling := (p.a = cur) ? p.b : p.a
            if (IsDescendant(mon, leafB, sibling))
                return pid
        }
        cur := pid
    }
    return 0
}

; Wendet die aktuellen Rechtecke auf alle Fenster des Teilbaums erneut an.
; skip: optionale Map hwnd -> true fuer Fenster, die bereits korrekt liegen.
ReapplySubtree(mon, nodeId, skip := 0) {
    global WinToLeaf, Layouts
    wasSuppressed := StateGet("SuppressMoveHighlight", false)
    StateSet("SuppressMoveHighlight", true)
    leaves := Layout_LeavesUnder(mon, nodeId)
    set := Map()
    for id in leaves
        set[id] := true
    for hwnd, info in WinToLeaf {
        if (skip && skip.Has(hwnd))
            continue
        if (info.mon = mon) && set.Has(info.leaf) {
            r := GetLeafRect(mon, info.leaf)
            MoveWindow(hwnd, r.L, r.T, r.R - r.L, r.B - r.T)
        }
    }
    StateSet("SuppressMoveHighlight", wasSuppressed)
    LogDebug(Format("ReapplySubtree: mon={}, node={}, leaves={} windows reapplied", mon, nodeId, leaves.Length))

    try {
        WindowPills_Invalidate()
    }
    catch Error as e {
        LogException(e, "Layout_SelectFirstLeaf: WindowPills_Invalidate failed")
    }
}

; =========================
; Layout Persistence (multi-monitor-safe)
; =========================
; Speichert alle Layouts als JSON-Datei (multi-monitor-safe).
Layout_SaveAll() {
    global Layouts
    StateSet("LayoutSavePending", false)
    try {
        SetTimer(Layout_FlushSave, 0)
    }
    catch Error as e {
        ; best effort
    }
    path := Layout_GetStoragePath()
    data := Layout_SerializeAll()
    try {
        layoutFile := FileOpen(path, "w", "UTF-8")
        if (layoutFile) {
            layoutFile.Write(jxon_dump(data, indent := 2))
            layoutFile.Close()
        }
    } catch {
        MsgBox "Layout_SaveAll(): Fehler beim Schreiben der Layout-Datei!"
    }
    LogInfo(Format("Layout_SaveAll: saved to {}", path))
}

; Plant ein verzögertes Speichern (debounced), um Schreiblast zu reduzieren.
Layout_ScheduleSave(delayMs := "") {
    if (delayMs = "")
        delayMs := StateGet("LayoutSaveDelayMs", 500)
    delay := 500
    try {
        delay := Integer(delayMs)
    }
    catch Error as e {
        delay := 500
    }
    if (delay < 1)
        delay := 1
    StateSet("LayoutSavePending", true)
    try {
        SetTimer(Layout_FlushSave, -delay)
    }
    catch Error as e {
        StateSet("LayoutSavePending", false)
        LogException(e, "Layout_ScheduleSave: SetTimer failed")
    }
}

Layout_FlushSave(*) {
    if (!StateGet("LayoutSavePending", false))
        return
    StateSet("LayoutSavePending", false)
    Layout_SaveAll()
}

; Laedt alle Layouts aus der JSON-Datei oder initialisiert Defaults.
; Dateiformat v2: { "version": 2, "monitors": { "<stabiler Key>": { name, index, root, next, nodes } } }
; Altes Format (Top-Level-Keys = Monitorindex) wird beim Laden migriert.
; Layouts nicht angeschlossener Monitore bleiben in MonitorsOffline erhalten und
; werden beim naechsten Speichern wieder mitgeschrieben.
Layout_LoadAll() {
    global Layouts, MonitorsOffline
    path := Layout_GetStoragePath()
    ; Map-Objekt beibehalten (Aliase AppState.Layouts/Layouts zeigen darauf)
    Layouts.Clear()
    MonitorsOffline.Clear()
    Monitors_Refresh(true)
    monCount := Monitors_Count()

    if (!FileExist(path)) {
        ; Wenn keine Datei existiert → Standardlayout für alle Monitore erstellen
        Loop monCount {
            Layout_Ensure(A_Index)
        }
        LogInfo("Layout_LoadAll: no file found, initialized defaults")
        return
    }

    try {
        text := FileRead(path, "UTF-8")
    } catch {
        MsgBox "Layout_LoadAll(): Fehler beim Lesen der Datei!"
        LogInfo("Layout_LoadAll: read failed")
        return
    }

    try {
        data := jxon_load(&text)
    } catch {
        MsgBox "Layout_LoadAll(): Fehler beim Parsen der Layout-JSON!"
        LogInfo("Layout_LoadAll: parse failed")
        return
    }

    if (data is Map && data.Has("monitors") && (data["monitors"] is Map)) {
        ; Format v2: nach stabilem Monitor-Key. Gelernte Aliase (Fallback-Key ->
        ; Device-ID) zuerst uebernehmen, dann die Registry damit neu aufbauen.
        if (data.Has("aliases") && (data["aliases"] is Map)) {
            Monitors_SetAliases(data["aliases"])
            Monitors_Refresh(true)
        }
        ; Erst alles parken, dann je angeschlossenem Monitor uebernehmen (stabiler
        ; Key vor Fallback-Key, damit alte Fallback-Eintraege nicht gewinnen).
        for key, layoutMap in data["monitors"] {
            if (!(layoutMap is Map))
                continue
            MonitorsOffline[key] := Layout_DeserializeMonitor(layoutMap)
        }
        for m in Monitors_Refresh().list {
            layout := Monitors_TakeOfflineLayout(m)
            if (layout)
                Layouts[m.index] := layout
        }
        for key, layout in MonitorsOffline
            LogInfo(Format("Layout_LoadAll: monitor [{}] not connected -> layout parked", key))
    } else if (data is Map) {
        ; Altes Format: Top-Level-Keys sind Monitorindizes der damaligen Sitzung
        for mon, layoutMap in data {
            monIdx := Layout_ToInt(mon, 0)
            if (!monIdx || !(layoutMap is Map))
                continue
            if (monIdx > monCount) {
                LogInfo(Format("Layout_LoadAll: legacy layout for monitor index {} dropped (not connected)", monIdx))
                continue
            }
            Layouts[monIdx] := Layout_DeserializeMonitor(layoutMap)
        }
        LogInfo("Layout_LoadAll: migrated legacy index-based layout file")
    }

    ; Sicherstellen, dass alle angeschlossenen Monitore Layouts haben
    Loop monCount {
        if (!Layouts.Has(A_Index))
            Layout_Ensure(A_Index)
    }

    ; Anzahl SnapAreas (Leaf-Knoten) pro Monitor ins Log schreiben
    for mon, layout in Layouts {
        leafCount := 0
        try {
            if (IsObject(layout) && layout.HasOwnProp("nodes") && IsObject(layout.nodes)) {
                for id, node in layout.nodes {
                    if (node.split = "")
                        leafCount += 1
                }
            }
        }
        LogInfo(Format("Layout_LoadAll: Loaded {} snapAreas for monitor {}", leafCount, mon))
    }

    LogInfo(Format("Layout_LoadAll: loaded layouts for {} monitors", Layouts.Count))
}

; Serialisiert die Layouts in eine Map-Struktur fuer JSON (Format v2, nach Monitor-Key).
Layout_SerializeAll() {
    global Layouts, MonitorsOffline, MonitorsKeyAlias
    monMap := Map()
    for mon, layout in Layouts {
        layoutMap := Layout_SerializeMonitor(layout)
        if (!layoutMap)
            continue
        key := Monitors_KeyFromIndex(mon)
        if (key = "")
            key := "index:" mon
        layoutMap["name"] := Monitors_NameFromIndex(mon)
        layoutMap["index"] := mon
        monMap[key] := layoutMap
    }
    ; Nicht angeschlossene Monitore mitschreiben, damit ihr Layout erhalten bleibt.
    ; Geparkte Layouts unter einem Fallback-Key, der inzwischen einer Device-ID
    ; zugeordnet ist, sind Altlasten und werden nicht mehr mitgeschrieben.
    for key, layout in MonitorsOffline {
        if (monMap.Has(key))
            continue
        if (MonitorsKeyAlias.Has(key) && (monMap.Has(MonitorsKeyAlias[key]) || MonitorsOffline.Has(MonitorsKeyAlias[key])))
            continue
        layoutMap := Layout_SerializeMonitor(layout)
        if (layoutMap)
            monMap[key] := layoutMap
    }
    aliases := Map()
    for fallback, id in MonitorsKeyAlias
        aliases[fallback] := id
    data := Map()
    data["version"] := 2
    data["monitors"] := monMap
    data["aliases"] := aliases
    return data
}

; Serialisiert ein einzelnes Layout-Objekt (root/next/nodes) in eine Map.
Layout_SerializeMonitor(layout) {
    if (!IsObject(layout) || !layout.HasOwnProp("nodes") || !IsObject(layout.nodes))
        return 0
    nodes := Map()
    for id, node in layout.nodes {
        nodeMap := Map()
        nodeMap["parent"] := node.parent
        nodeMap["split"] := node.split
        nodeMap["frac"] := node.frac
        nodeMap["a"] := node.a
        nodeMap["b"] := node.b
        nodes[String(id)] := nodeMap
    }
    layoutMap := Map()
    layoutMap["root"] := layout.root
    layoutMap["next"] := layout.next
    layoutMap["nodes"] := nodes
    layoutMap["preset"] := layout.HasOwnProp("preset") ? String(layout.preset) : ""
    return layoutMap
}

; Baut aus einer geladenen Map ein Layout-Objekt (root/next/nodes).
Layout_DeserializeMonitor(layoutMap) {
    nodes := Map()
    if (layoutMap.Has("nodes") && IsObject(layoutMap["nodes"])) {
        for id, node in layoutMap["nodes"] {
            nid := Layout_ToInt(id, 1)
            nodes[nid] := {
                id: nid,
                parent: Layout_ToInt(node.Has("parent") ? node["parent"] : 0, 0),
                split: node.Has("split") ? node["split"] : "",
                frac: node.Has("frac") ? node["frac"] : 0.5,
                a: Layout_ToInt(node.Has("a") ? node["a"] : 0, 0),
                b: Layout_ToInt(node.Has("b") ? node["b"] : 0, 0)
            }
        }
    }
    return {
        root: Layout_ToInt(layoutMap.Has("root") ? layoutMap["root"] : 1, 1),
        next: Layout_ToInt(layoutMap.Has("next") ? layoutMap["next"] : (nodes.Count + 1), nodes.Count + 1),
        nodes: nodes,
        preset: layoutMap.Has("preset") ? String(layoutMap["preset"]) : ""
    }
}

; Konvertiert einen Wert in Integer mit Default bei Fehler.
Layout_ToInt(value, default := 0) {
    try {
        return Integer(value)
    }
    catch Error as e {
        return default
    }
}

; Pfad zur Layout-JSON-Datei im Script-Verzeichnis.
Layout_GetStoragePath() {
    return A_ScriptDir "\WinSnap_layouts.json"
}

; Pfad zur AutoSnap-Blacklist-Datei im Script-Verzeichnis.
BlackList_GetStoragePath() {
    return A_ScriptDir "\WinSnap_BlackList.json"
}

; Vorkompilierter Index der Regex-Regeln der Blacklist: {className, pattern, key}.
; Spart bei jeder Fensterpruefung das Durchlaufen der gesamten Blacklist-Map.
global AutoSnapBlackListRegex := []

BlackList_RebuildIndex() {
    global AutoSnapBlackList, AutoSnapBlackListRegex
    BlackList_Ensure()
    rules := []
    for key, flag in AutoSnapBlackList {
        if (!flag)
            continue
        if (InStr(key, "titleRegex:") = 1)
            rules.Push({ className:"", pattern:SubStr(key, 12), key:key })
        else if (RegExMatch(key, "^class:(.*?)\|titleRegex:(.*)$", &m))
            rules.Push({ className:m[1], pattern:m[2], key:key })
    }
    AutoSnapBlackListRegex := rules
}

; Laedt die AutoSnap-Blacklist aus JSON.
BlackList_Load() {
    global AutoSnapBlackList, AutoSnapBlackListRegex
    path := BlackList_GetStoragePath()
    AutoSnapBlackList := Map()
    AutoSnapBlackListRegex := []
    if (!FileExist(path))
        return
    try {
        text := FileRead(path, "UTF-8")
        data := jxon_load(&text)
    } catch {
        LogInfo("BlackList_Load: failed to read or parse file")
        return
    }
    if !(data is Map)
        return
    ; Keys werden unverändert übernommen (z.B. "exe:foo|class:Bar").
    for key, flag in data {
        if (!key || !flag)
            continue
        AutoSnapBlackList[key] := true
    }
    BlackList_RebuildIndex()
}

; Speichert die aktuelle AutoSnap-Blacklist als JSON.
BlackList_Save() {
    global AutoSnapBlackList
    path := BlackList_GetStoragePath()
    if (!IsSet(AutoSnapBlackList) || !(AutoSnapBlackList is Map))
        AutoSnapBlackList := Map()
    data := Map()
    for key, flag in AutoSnapBlackList {
        if (flag)
            data[key] := true
    }
    try {
        f := FileOpen(path, "w", "UTF-8")
        if (f) {
            f.Write(jxon_dump(data, indent := 2))
            f.Close()
        }
    } catch {
        MsgBox "BlackList_Save(): Fehler beim Schreiben der BlackList-Datei!"
    }
    BlackList_RebuildIndex()
    LogInfo(Format("BlackList_Save: saved to {}", path))
}

BlackList_Ensure() {
    global AutoSnapBlackList
    if (!IsSet(AutoSnapBlackList) || !(AutoSnapBlackList is Map))
        AutoSnapBlackList := Map()
}

BlackList_GetWindowIdentity(hwnd) {
    if (!hwnd)
        return 0
    if (!DllCall("IsWindow", "ptr", hwnd) || !WinExist("ahk_id " hwnd))
        return 0
    try {
        exe := WinGetProcessName("ahk_id " hwnd)
    } catch {
        exe := ""
    }
    try {
        className := WinGetClass("ahk_id " hwnd)
    } catch {
        className := ""
    }
    try {
        title := WinGetTitle("ahk_id " hwnd)
    } catch {
        title := ""
    }
    if (!exe && !className && !title)
        return 0
    return { exe:exe, className:className, title:title }
}

BlackList_FormatWindowLabel(exe := "", className := "", title := "") {
    label := exe ? exe : ""
    if (className)
        label := label ? label . " (" . className . ")" : className
    if (!label && title)
        label := title
    return label
}

BlackList_GetExactCandidateKeys(exe := "", className := "", title := "") {
    keys := []
    exeKey := exe ? "exe:" . StrLower(exe) : ""
    classKey := className ? "class:" . className : ""
    titleKey := title ? "title:" . title : ""
    if (exeKey && className)
        keys.Push(exeKey . "|class:" . className)
    if (className)
        keys.Push(classKey)
    if (title)
        keys.Push(titleKey)
    if (className && title)
        keys.Push(classKey . "|title:" . title)
    return keys
}

BlackList_GetMatchingKeys(exe := "", className := "", title := "") {
    global AutoSnapBlackList, AutoSnapBlackListRegex
    BlackList_Ensure()
    matches := []
    seen := Map()
    for key in BlackList_GetExactCandidateKeys(exe, className, title) {
        if (AutoSnapBlackList.Has(key) && !seen.Has(key)) {
            matches.Push(key)
            seen[key] := true
        }
    }
    if (title) {
        for rule in AutoSnapBlackListRegex {
            if (seen.Has(rule.key))
                continue
            if (rule.className != "" && rule.className != className)
                continue
            if (BlackList_TitleRegexMatches(rule.pattern, title, rule.key)) {
                matches.Push(rule.key)
                seen[rule.key] := true
            }
        }
    }
    return matches
}

; Bestimmt, ob ein Fenster vom AutoSnap ausgeschlossen ist.
; Unterstuetzte Keys: exe+class, class, title, class+title sowie titleRegex und class+titleRegex.
IsBlacklistedExe(exe, className := "", title := "") {
    return BlackList_GetMatchingKeys(exe, className, title).Length > 0
}

BlackList_TitleRegexMatches(pattern, title, key := "") {
    if (pattern = "" || title = "")
        return false
    try {
        return !!RegExMatch(title, pattern)
    } catch Error as e {
        label := key ? key : pattern
        LogException(e, "BlackList_TitleRegexMatches: invalid regex " . label)
        return false
    }
}

BlackList_EscapeRegex(text) {
    special := "\.^$|?*+()[]{}"
    out := ""
    Loop Parse text {
        ch := A_LoopField
        if (InStr(special, ch))
            out .= "\" . ch
        else
            out .= ch
    }
    return out
}

BlackList_RequestTitleRegex(title) {
    defaultPattern := "^" . BlackList_EscapeRegex(title) . "$"
    try {
        ib := InputBox("RegEx fuer den Fenstertitel:", "AutoSnap-Blacklist", "w520 h140", defaultPattern)
    } catch Error as e {
        LogException(e, "BlackList_RequestTitleRegex: InputBox failed")
        return ""
    }
    if (ib.Result != "OK")
        return ""
    pattern := Trim(ib.Value)
    if (pattern = "") {
        ShowTrayTip("Leerer RegEx - nicht hinzugefuegt", 1500)
        return ""
    }
    try {
        RegExMatch(title, pattern)
    } catch Error as e {
        MsgBox("Ungueltiger RegEx:`n" . pattern, "AutoSnap-Blacklist")
        LogException(e, "BlackList_RequestTitleRegex: invalid regex")
        return ""
    }
    return pattern
}

BlackList_AddWindowRule(exe := "", className := "", title := "", mode := "processClass") {
    global AutoSnapBlackList
    BlackList_Ensure()

    if (mode = "processClass") {
        if (!exe || !className) {
            ShowTrayTip("Prozess oder Fensterklasse fehlt", 1500)
            return 0
        }
        key := "exe:" . StrLower(exe) . "|class:" . className
        label := BlackList_FormatWindowLabel(exe, className, title)
        modeLabel := "Prozess+Klasse"
    } else if (mode = "class") {
        if (!className) {
            ShowTrayTip("Keine Fensterklasse vorhanden", 1500)
            return 0
        }
        key := "class:" . className
        label := className
        modeLabel := "Klasse"
    } else if (mode = "title") {
        if (!title) {
            ShowTrayTip("Kein Fenstertitel vorhanden", 1500)
            return 0
        }
        pattern := BlackList_RequestTitleRegex(title)
        if (pattern = "")
            return 0
        key := "titleRegex:" . pattern
        label := pattern
        modeLabel := "Titel-RegEx"
    } else if (mode = "classTitle") {
        if (!className) {
            ShowTrayTip("Keine Fensterklasse vorhanden", 1500)
            return 0
        }
        if (!title) {
            ShowTrayTip("Kein Fenstertitel vorhanden", 1500)
            return 0
        }
        pattern := BlackList_RequestTitleRegex(title)
        if (pattern = "")
            return 0
        key := "class:" . className . "|titleRegex:" . pattern
        label := className . " + " . pattern
        modeLabel := "Klasse+Titel-RegEx"
    } else {
        ShowTrayTip("Unbekannter Blacklist-Modus", 1500)
        return 0
    }

    already := AutoSnapBlackList.Has(key)
    if (!already) {
        AutoSnapBlackList[key] := true
        try BlackList_Save()
    }
    return { key:key, label:label, mode:mode, modeLabel:modeLabel, already:already }
}

BlackList_AddWindowRuleByHwnd(hwnd, mode := "processClass") {
    info := BlackList_GetWindowIdentity(hwnd)
    if (!info)
        return
    result := BlackList_AddWindowRule(info.exe, info.className, info.title, mode)
    if (!result)
        return
    if (result.already) {
        ShowTrayTip("Bereits auf AutoSnap-Blacklist: " . result.label, 1500)
        LogInfo(Format("BlackList_AddWindowRuleByHwnd: already key={}", result.key))
    } else {
        ShowTrayTip("AutoSnap Blacklist hinzugefuegt (" . result.modeLabel . "): " . result.label, 1500)
        LogInfo(Format("BlackList_AddWindowRuleByHwnd: added key={}", result.key))
    }
}

BlackList_RemoveMatchingRules(exe := "", className := "", title := "") {
    global AutoSnapBlackList
    BlackList_Ensure()
    matches := BlackList_GetMatchingKeys(exe, className, title)
    for key in matches {
        if (AutoSnapBlackList.Has(key))
            AutoSnapBlackList.Delete(key)
    }
    if (matches.Length)
        try BlackList_Save()
    return matches.Length
}

BlackList_RemoveWindowRulesByHwnd(hwnd) {
    info := BlackList_GetWindowIdentity(hwnd)
    if (!info)
        return
    removed := BlackList_RemoveMatchingRules(info.exe, info.className, info.title)
    label := BlackList_FormatWindowLabel(info.exe, info.className, info.title)
    if (!removed) {
        ShowTrayTip("Nicht auf AutoSnap-Blacklist: " . label, 1500)
        return
    }
    ShowTrayTip("AutoSnap Blacklist entfernt (" . removed . "): " . label, 1500)
    LogInfo(Format("BlackList_RemoveWindowRulesByHwnd: removed {} rules for exe={}, class={}, title={}", removed, info.exe, info.className, info.title))
}

BlackList_AddDisabledMenuItem(m, label) {
    m.Add(label, (*) => 0)
    m.Disable(label)
}

BlackList_AddMenuItems(m, hwnd) {
    info := BlackList_GetWindowIdentity(hwnd)
    if (!info)
        return false
    if (IsBlacklistedExe(info.exe, info.className, info.title)) {
        m.Add("Aus AutoSnap-Blacklist entfernen", (*) => BlackList_RemoveWindowRulesByHwnd(hwnd))
    } else {
        BlackList_AddDisabledMenuItem(m, "Aus AutoSnap-Blacklist entfernen")
    }

    if (info.exe && info.className)
        m.Add("Zu AutoSnap-Blacklist hinzufuegen (Prozess+Klasse)", (*) => BlackList_AddWindowRuleByHwnd(hwnd, "processClass"))
    else
        BlackList_AddDisabledMenuItem(m, "Zu AutoSnap-Blacklist hinzufuegen (Prozess+Klasse)")

    if (info.className)
        m.Add("Zu AutoSnap-Blacklist hinzufuegen (Klasse)", (*) => BlackList_AddWindowRuleByHwnd(hwnd, "class"))
    else
        BlackList_AddDisabledMenuItem(m, "Zu AutoSnap-Blacklist hinzufuegen (Klasse)")

    if (info.title) {
        m.Add("Zu AutoSnap-Blacklist hinzufuegen (Titel-RegEx)", (*) => BlackList_AddWindowRuleByHwnd(hwnd, "title"))
        if (info.className)
            m.Add("Zu AutoSnap-Blacklist hinzufuegen (Klasse+Titel-RegEx)", (*) => BlackList_AddWindowRuleByHwnd(hwnd, "classTitle"))
        else
            BlackList_AddDisabledMenuItem(m, "Zu AutoSnap-Blacklist hinzufuegen (Klasse+Titel-RegEx)")
    } else {
        BlackList_AddDisabledMenuItem(m, "Zu AutoSnap-Blacklist hinzufuegen (Titel-RegEx)")
        BlackList_AddDisabledMenuItem(m, "Zu AutoSnap-Blacklist hinzufuegen (Klasse+Titel-RegEx)")
    }
    return true
}


; --- Pill-Blacklist -----------------------------------------------------------

PillBlackList_GetStoragePath() {
    return A_ScriptDir "\WinSnap_PillBlackList.json"
}

PillBlackList_Load() {
    global PillBlackList
    path := PillBlackList_GetStoragePath()
    PillBlackList := Map()
    if (!FileExist(path))
        return
    try {
        text := FileRead(path, "UTF-8")
        data := jxon_load(&text)
    } catch {
        LogInfo("PillBlackList_Load: failed to read or parse file")
        return
    }
    if !(data is Map)
        return
    for key, flag in data {
        if (!key || !flag)
            continue
        PillBlackList[key] := true
    }
}

PillBlackList_Save() {
    global PillBlackList
    path := PillBlackList_GetStoragePath()
    if (!IsSet(PillBlackList) || !(PillBlackList is Map))
        PillBlackList := Map()
    data := Map()
    for key, flag in PillBlackList {
        if (flag)
            data[key] := true
    }
    try {
        f := FileOpen(path, "w", "UTF-8")
        if (f) {
            f.Write(jxon_dump(data, indent := 2))
            f.Close()
        }
    } catch {
        MsgBox "PillBlackList_Save(): Fehler beim Schreiben der PillBlackList-Datei!"
    }
    LogInfo(Format("PillBlackList_Save: saved to {}", path))
}

; Prueft, ob ein Fenster (nach Klasse, Titel oder Klasse+Titel) auf der Pill-Blacklist steht.
IsPillBlacklisted(className, title := "") {
    global PillBlackList
    if (!IsSet(PillBlackList) || !(PillBlackList is Map))
        PillBlackList := Map()
    if (className && PillBlackList.Has("class:" . className))
        return true
    if (title && PillBlackList.Has("title:" . title))
        return true
    if (className && title && PillBlackList.Has("class:" . className . "|title:" . title))
        return true
    if (title) {
        titleRegexPrefix := "titleRegex:"
        comboRegexPrefix := className ? "class:" . className . "|titleRegex:" : ""
        for key, flag in PillBlackList {
            if (!flag)
                continue
            if (InStr(key, titleRegexPrefix) = 1) {
                pattern := SubStr(key, StrLen(titleRegexPrefix) + 1)
                if (PillBlackList_TitleRegexMatches(pattern, title, key))
                    return true
            } else if (comboRegexPrefix && InStr(key, comboRegexPrefix) = 1) {
                pattern := SubStr(key, StrLen(comboRegexPrefix) + 1)
                if (PillBlackList_TitleRegexMatches(pattern, title, key))
                    return true
            }
        }
    }
    return false
}

PillBlackList_TitleRegexMatches(pattern, title, key := "") {
    if (pattern = "" || title = "")
        return false
    try {
        return !!RegExMatch(title, pattern)
    } catch Error as e {
        label := key ? key : pattern
        LogException(e, "PillBlackList_TitleRegexMatches: invalid regex " . label)
        return false
    }
}


; Window Leaf Assignments speichern/laden
; Speichert eine Zuordnung (exe+title) fuer ein Leaf des Monitors.
SaveLeafAssignment(mon, leafId, hwnd) {
    global Layouts
    Layout_Ensure(mon)

    if (!hwnd)
        return
    try {
        if (!DllCall("IsWindow", "ptr", hwnd) || !WinExist("ahk_id " hwnd))
            return
    }
    catch Error as e {
        return
    }

    try {
        exe := WinGetProcessName("ahk_id " hwnd)
    }
    catch Error as e {
        return
    }
    try {
        title := WinGetTitle("ahk_id " hwnd)
    }
    catch Error as e {
        return
    }
    if (!exe || !title)
        return

    ; Initialisiere assignments-Array falls nicht vorhanden
    if (!Layouts[mon].HasOwnProp("assignments"))
        Layouts[mon].assignments := []

    assignments := Layouts[mon].assignments

    ; Duplikate entfernen
    for i, entry in assignments {
        if (entry.exe = exe && entry.title = title) {
            assignments.RemoveAt(i)
            break
        }
    }

    assignments.Push({leaf:leafId, exe:exe, title:title})

    Layout_ScheduleSave()
    LogInfo(Format("SaveLeafAssignment: mon={}, leaf={}, exe={}, title={} -> queued", mon, leafId, exe, title))
}

; Snappt bekannte (zugeordnete) Fenster an ihr Leaf, falls noetig.
AutoSnap_AssignedWindows() {
    global Layouts
    if (StateGet("ScriptPaused", false))
        return
    if (StateGet("DisplayChangePending", false))
        return
    for mon, layout in Layouts {
        if (!IsObject(layout) || !layout.HasOwnProp("assignments"))
            continue
        if (!Monitors_IsValid(mon))
            continue

        for entry in layout.assignments {
            if (!entry.HasOwnProp("exe") || !entry.HasOwnProp("title") || !entry.HasOwnProp("leaf"))
                continue

            try {
                ; Nach Fenster suchen, das zu exe UND title passt
                list := WinGetList()
                for hwnd in list {
                    winExe := WinGetProcessName("ahk_id " hwnd)
                    winTitle := WinGetTitle("ahk_id " hwnd)

                    if (winExe = entry.exe && winTitle = entry.title) {
                        r := GetLeafRect(mon, entry.leaf)
                        WinGetPos &x, &y, &w, &h, "ahk_id " hwnd
                        if (Abs(r.L - x) > 5 || Abs(r.T - y) > 5) {
                            LeafAttachWindow(hwnd, mon, entry.leaf, false)
                            LogInfo(Format("AutoSnap_AssignedWindows: attach hwnd={} to mon={}, leaf={}", hwnd, mon, entry.leaf))
                        }
                        break
                    }
                }
            } catch {
                ; Ignorieren, falls Fehler
            }
        }
    }
}

; Sucht ein Fensterhandle nach Prozessname und optional Titelteil.
FindWindow(exe, title := "") {
    idList := WinGetList()
    for hwnd in idList {
        try {
            thisExe := WinGetProcessName("ahk_id " hwnd)
            thisTitle := WinGetTitle("ahk_id " hwnd)
            if (thisExe = exe && (title = "" || InStr(thisTitle, title)))
                return hwnd
        }
        catch Error as e {
            LogError("FindWindow: query failed")
        }
    }
    return 0
}

; Auto-Snap fuer Fenster:
; - Alle nicht geblacklisteten Fenster werden einer SnapArea zugeordnet.
; - Neue Fenster ohne Leaf-Zuordnung werden in die aktuell aktive SnapArea gesnappt.
; - Bereits zugeordnete Fenster werden bei Bedarf in ihr Leaf zurueckgesetzt (z.B. nach Restore).
; Ermittelt die Ziel-SnapArea fuer noch unzugeordnete Fenster (aktive Area, sonst Fallback).
AutoSnap_GetTarget() {
    global Layouts
    ctx := ApplyManualNavigation(GetLeafNavigationContext())
    if (!ctx.mon || !Monitors_IsValid(ctx.mon)) {
        if (Monitors_Count() = 0)
            return 0
        ctx.mon := 1
        ctx.leaf := 0
    }
    Layout_Ensure(ctx.mon)
    if (!Layouts.Has(ctx.mon))
        return 0
    ctx.leaf := Layout_ResolveLeaf(ctx.mon, ctx.leaf)
    if (!ctx.leaf)
        return 0
    return { mon:ctx.mon, leaf:ctx.leaf }
}

; Verarbeitet ein einzelnes Fenster: Blacklist pruefen, ein zugeordnetes Fenster
; ggf. in sein Leaf zurueckholen, ein unzugeordnetes in die Ziel-Area einsortieren.
AutoSnap_ProcessWindow(hwnd, target) {
    global Layouts, WinToLeaf, ExpandedWindows
    if (!IsCollectibleSnapWindow(hwnd))
        return false

    ; Prozessname/Klasse ermitteln und ggf. Blacklist pruefen
    try {
        exe := WinGetProcessName("ahk_id " hwnd)
    } catch {
        exe := ""
    }
    try {
        className := WinGetClass("ahk_id " hwnd)
    } catch {
        className := ""
    }
    try {
        title := WinGetTitle("ahk_id " hwnd)
    } catch {
        title := ""
    }
    if ((exe || className || title) && IsBlacklistedExe(exe, className, title))
        return false

    ; Bereits einem Leaf zugeordnet? -> sicherstellen, dass es in seinem Leaf liegt.
    if (WinToLeaf.Has(hwnd)) {
        info := WinToLeaf[hwnd]
        mon := info.mon
        leaf := info.leaf
        if (!Monitors_IsValid(mon) || !Layouts.Has(mon) || !Layouts[mon].nodes.Has(leaf))
            return false ; Zuordnung veraltet (Monitor weg) -> wird vom Monitor-Handler bereinigt
        ; Bewusst vergroesserte Fenster (Expand ueber Nachbar-Area, Maximiert) nicht
        ; zurueckholen: ihre Mitte liegt zwangslaeufig ausserhalb des Leafs.
        if (ExpandedWindows.Has(hwnd))
            return false
        try {
            mm := WinGetMinMax("ahk_id " hwnd)
        } catch {
            mm := 0
        }
        if (mm = 1)
            return false
        r := GetLeafRectPx(mon, leaf)
        try {
            WinGetPos &x, &y, &w, &h, "ahk_id " hwnd
        } catch {
            return false
        }
        cx := x + (w / 2)
        cy := y + (h / 2)
        if (cx < r.L || cx > r.R || cy < r.T || cy > r.B) {
            SnapWindowToLeaf(hwnd, mon, leaf)
            return true
        }
        return false
    }

    ; Fenster eines gerade abgesteckten Monitors: in der Karenzzeit nicht in die
    ; aktive Area ziehen, der Monitor-Handler sortiert es ein oder holt es zurueck.
    if (Monitors_IsOrphanPending(hwnd))
        return false

    ; Noch keinem Leaf zugeordnet -> in die aktive SnapArea einsortieren.
    if (!target)
        return false
    SnapWindowToLeaf(hwnd, target.mon, target.leaf)
    return true
}

; Vollscan ueber alle Fenster (Start, Resume). Im laufenden Betrieb reagiert der
; Shell-Hook pro Fenster ueber AutoSnap_Window(), statt bei jeder Aktivierung
; alle Fenster samt Blacklist-Regex durchzugehen.
AutoSnap_NewlyStartedWindows() {
    if (StateGet("ScriptPaused", false) || StateGet("DisplayChangePending", false))
        return
    target := AutoSnap_GetTarget()
    if (!target)
        return
    try {
        all := WinGetList()
    } catch Error as e {
        LogException(e, "AutoSnap_NewlyStartedWindows: WinGetList failed")
        return
    }
    for hwnd in all
        AutoSnap_ProcessWindow(hwnd, target)
}

; Ein einzelnes Fenster (Shell-Hook: erstellt/aktiviert) einsortieren.
AutoSnap_Window(hwnd) {
    if (!hwnd)
        return
    if (StateGet("ScriptPaused", false) || StateGet("DisplayChangePending", false))
        return
    try {
        if (!DllCall("IsWindow", "ptr", hwnd) || !WinExist("ahk_id " hwnd))
            return
    }
    catch Error as e {
        return
    }
    target := AutoSnap_GetTarget()
    AutoSnap_ProcessWindow(hwnd, target)
}

; Bewegt ein Fenster in das Ziel-Leaf und aktualisiert das Mapping.
SnapWindowToLeaf(hwnd, mon, leafId) {
    rect := GetLeafRect(mon, leafId)
    MoveWindow(hwnd, rect.L, rect.T, rect.R - rect.L, rect.B - rect.T)
    ; Beim AutoSnap nicht die Auswahl/Highlight ändern
    LeafAttachWindow(hwnd, mon, leafId, false)
    LogInfo(Format("SnapWindowToLeaf: hwnd={} -> mon={}, leaf={}", hwnd, mon, leafId))
}




; =========================
; Layout Presets (per monitor)
; =========================

; Loescht Leaf-/Fensterzuordnungen und Auswahlinfos fuer den Monitor.
Layout_ClearMonitorState(mon) {
    global LeafWindows, WinToLeaf, CurrentLeafSelection, CurrentHighlight
    delKeys := []
    for key in LeafWindows {
        try {
            parts := StrSplit(key, ":")
            if (parts.Length >= 1 && Integer(parts[1]) = mon)
                delKeys.Push(key)
        }
    }
    for k in delKeys
        LeafWindows.Delete(k)
    delHwnd := []
    for hwnd, info in WinToLeaf {
        if (info.mon = mon)
            delHwnd.Push(hwnd)
    }
    for h in delHwnd
        WinToLeaf.Delete(h)
    try {
        if (CurrentLeafSelection.Has(mon))
            CurrentLeafSelection.Delete(mon)
    }
    ; Manuelle Navigation und ggf. aktives Highlight fr diesen Monitor zurcksetzen
    try {
        ManualNav_Clear(mon)
    }
    catch Error as e {
        LogError("Layout_ResetMonitor: ManualNav_Clear failed")
    }
    try {
        if (CurrentHighlight.mon = mon)
            HideHighlight()
    }

    try {
        SnappedWindows_ScheduleWrite()
    }
    catch Error as e {
        LogException(e, "Layout_ClearMonitorState: SnappedWindows_ScheduleWrite failed")
    }
}

; Setzt das Layout eines Monitors zurueck und waehlt das erste Leaf.
Layout_ResetMonitor(mon) {
    global Layouts
    if (Layouts.Has(mon))
        Layouts.Delete(mon)
    Layout_Ensure(mon)
    Layout_ClearMonitorState(mon)
    LogInfo(Format("Layout_ResetMonitor: mon={}", mon))
    Layout_SelectFirstLeaf(mon)
}

; Preset: Erzeugt Spaltenlayout gem. Gewichten fracs.
Layout_SetMonitorColumns(mon, fracs) {
    global Layouts
    if !(fracs is Array)
        return
    Layout_ResetMonitor(mon)
    root := Layouts[mon].root
    total := 0.0
    for v in fracs
        total += v
    if (total <= 0)
        total := 1.0
    remaining := total
    curLeaf := root
    i := 1
    while (i <= fracs.Length - 1) {
        share := fracs[i] / remaining
        Layout_SplitLeaf(mon, curLeaf, "v")
        n := Layouts[mon].nodes[curLeaf]
        n.frac := ClampFrac(share)
        Layouts[mon].nodes[curLeaf] := n
        nextLeaf := n.b
        remaining -= fracs[i]
        curLeaf := nextLeaf
        i += 1
    }
    Layout_SaveAll()
    LogInfo(Format("Layout_SetMonitorColumns: mon={}, cols={}", mon, fracs.Length))
    Layout_SelectFirstLeaf(mon)
}

; Preset: Erzeugt 2x2-Quadrantenlayout fuer den Monitor.
Layout_SetMonitorQuadrants(mon) {
    global Layouts
    Layout_ResetMonitor(mon)
    root := Layouts[mon].root
    Layout_SplitLeaf(mon, root, "h")
    nr := Layouts[mon].nodes[root]
    nr.frac := ClampFrac(0.5)
    Layouts[mon].nodes[root] := nr
    top := nr.a
    Layout_SplitLeaf(mon, top, "v")
    nt := Layouts[mon].nodes[top]
    nt.frac := ClampFrac(0.5)
    Layouts[mon].nodes[top] := nt
    bottom := nr.b
    Layout_SplitLeaf(mon, bottom, "v")
    nb := Layouts[mon].nodes[bottom]
    nb.frac := ClampFrac(0.5)
    Layouts[mon].nodes[bottom] := nb
    Layout_SaveAll()
    LogInfo(Format("Layout_SetMonitorQuadrants: mon={}", mon))
    Layout_SelectFirstLeaf(mon)
}

; Wählt ein stabiles erstes Leaf (links oben) für den Monitor
; Waehlt das links-oben gelegene erste Leaf aus.
Layout_SelectFirstLeaf(mon) {
    Layout_Ensure(mon)
    rects := Layout_AllLeafRects(mon)
    if (rects.Count = 0)
        return
    bestId := 0
    bestL := 10**9, bestT := 10**9
    for id, r in rects {
        px := ToPixelRect(mon, r)
        if (px.L < bestL) || (px.L = bestL && px.T < bestT) {
            bestL := px.L
            bestT := px.T
            bestId := id
        }
    }
    if (bestId)
        SelectLeaf(mon, bestId, "manual")

    try {
        WindowPills_Invalidate()
    }
    catch Error as e {
        LogException(e, "Layout_SelectFirstLeaf: WindowPills_Invalidate failed")
    }
}
