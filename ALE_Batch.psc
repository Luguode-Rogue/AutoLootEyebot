Scriptname ALE_Batch Native Hidden

ObjectReference[] Function DoorScan(Cell[] cells, int area, int mode, float meters) Global Native
ObjectReference[] Function GuideScan(Cell[] cells, int area, int mode) Global Native
; 0 legacy exclusions, 1 containers, 2 merchants, 3/4 automatic without/with theft.
; 5 selects harvestable Mirelurk eggs from local activators.
; 10 + 2 * manual category + theft bit selects and orders the requested sources.
ObjectReference[] Function SelectRefs(ObjectReference[] refs, int mode) Global Native
ObjectReference[] Function Gather(Cell[] cells, Actor[] actors, int origin, int batch, float[] center) Global Native
ObjectReference[] Function Nearby(Cell[] cells, int areaID, float x, float y, float startX, float startY) Global Native
bool Function PlaceGrid(ObjectReference[] refs, int batch, float[] xyz) Global Native
; Phase 3 appends displaced indices after the phase 2 header and strict indices.
int[] Function Inspect(ObjectReference[] moved, int batch, int phase) Global Native


bool Function ApplyLabels(int language) Global Native

; Actual deposits, status, failed form ID, failed delta
int[] Function StoreMaterials(int bodyID, int binID, bool theft) Global Native
int[] Function StoreExcept(int bodyID, int binID, bool theft, int reservedID) Global Native
ObjectReference[] Function Tagged(ObjectReference[] refs, int tag) Global Native
ObjectReference[] Function NearbyTagged(Cell[] cells, int areaID, float x, float y, float startX, float startY, int tag) Global Native
int Function PrepareInventory(int refID) Global Native
bool Function ProtectedLoot(Form item) Global Native
