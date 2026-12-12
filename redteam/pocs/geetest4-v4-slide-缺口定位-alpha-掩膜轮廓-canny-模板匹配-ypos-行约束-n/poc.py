# 输入 bg.png / slice.png / ypos（来自 /load 的 data）
import cv2, numpy as np, json, sys
bgp, slp, ypos = sys.argv[1], sys.argv[2], int(float(sys.argv[3]))
bg = cv2.imread(bgp, cv2.IMREAD_COLOR); sl = cv2.imread(slp, cv2.IMREAD_UNCHANGED)
bgg = cv2.cvtColor(bg, cv2.COLOR_BGR2GRAY); slg = cv2.cvtColor(sl[:, :, :3], cv2.COLOR_BGR2GRAY)
mask = (sl[:, :, 3] > 128).astype(np.uint8)
core = cv2.erode(mask, np.ones((7, 7), np.uint8))
h, w = mask.shape; BH, BW = bgg.shape
ylo, yhi = max(0, ypos - 2), min(BH - h, ypos + 2)

shape_outline = cv2.Canny((mask * 255).astype(np.uint8), 50, 150)
edges_bg = cv2.dilate(cv2.Canny(bgg, 50, 150), np.ones((2, 2), np.uint8))
r = cv2.matchTemplate(edges_bg.astype(np.float32), shape_outline.astype(np.float32), cv2.TM_CCORR_NORMED)
r[:ylo, :] = -1; r[yhi + 1:, :] = -1
_, ss, _, (sx, sy) = cv2.minMaxLoc(np.nan_to_num(r, nan=-1))

# NCC over core mask, y restricted
best = (-1, 0, 0)
xv = slg[core > 0].astype(np.float32); xv -= xv.mean(); xd = np.sqrt((xv ** 2).sum()) + 1e-9
for gy in range(max(0, ypos - 4), min(BH - h, ypos + 4) + 1):
    for gx in range(0, BW - w + 1):
        roi = bgg[gy:gy + h, gx:gx + w].astype(np.float32)[core > 0]; roi -= roi.mean()
        c = float((roi * xv).sum() / ((np.sqrt((roi ** 2).sum()) + 1e-9) * xd))
        if c > best[0]: best = (c, gx, gy)
nx, ny = best[1], best[2]

dark = cv2.matchTemplate((255 - bgg).astype(np.float32), (mask * 255).astype(np.float32), cv2.TM_CCORR_NORMED)
dark[:ylo, :] = -1; dark[yhi + 1:, :] = -1
_, ds, _, (dx, dy) = cv2.minMaxLoc(np.nan_to_num(dark, nan=-1))

x = sx  # 主信号：形状轮廓
if abs(ny - ypos) <= 2 and best[0] >= 0.80 and abs(nx - sx) <= 8: x = nx
elif abs(dx - sx) <= 4 and ds >= 0.8: x = sx
elif ss < 0.22 and best[0] >= 0.5 and abs(ny - ypos) <= 2: x = nx
elif ss < 0.22 and ds >= 0.8: x = dx
print(json.dumps({"x": int(x), "shape": [sx, sy, round(float(ss), 4)], "ncc": [nx, ny, round(best[0], 4)], "dark": [dx, dy, round(float(ds), 4)]}))