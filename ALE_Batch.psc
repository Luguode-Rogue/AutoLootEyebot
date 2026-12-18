Scriptname ALE_Batch Native Hidden

ObjectReference[] Function DoorScan(Cell[] cells, int area, int mode, float meters) Global Native
ObjectReference[] Function GuideScan(Cell[] cells, int area, int mode) Global Native
ObjectReference[] Function SelectRefs(ObjectReference[] refs, int mode) Global Native
ObjectReference[] Function Gather(Cell[] cells, Actor[] actors, int origin, int batch, float[] center) Global Native
ObjectReference[] Function Nearby(Cell[] cells, int areaID, float x, float y, float startX, float startY) Global Native
bool Function PlaceGrid(ObjectReference[] refs, int batch, float[] xyz) Global Native
int[] Function Inspect(ObjectReference[] moved, int batch, int phase) Global Native


bool Function ApplyLabels(int language) Global Native
