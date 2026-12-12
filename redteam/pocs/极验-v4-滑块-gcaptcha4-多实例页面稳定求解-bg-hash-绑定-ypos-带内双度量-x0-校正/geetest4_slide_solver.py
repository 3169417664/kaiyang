def gap_of2(bg, sl, ypos):
    a = sl[:, :, 3] if sl.shape[2] == 4 else np.full(sl.shape[:2], 255, np.uint8)
    ys, xs = np.where(a > 10)
    x0, x1, y0, y1 = int(xs.min()), int(xs.max()) + 1, int(ys.min()), int(ys.max()) + 1
    tpl = sl[y0:y1, x0:x1, :3]
    mask = cv2.erode((a[y0:y1, x0:x1] > 10).astype(np.uint8), np.ones((3, 3), np.uint8))
    g = cv2.cvtColor(bg, cv2.COLOR_BGR2GRAY); tg = cv2.cvtColor(tpl, cv2.COLOR_BGR2GRAY)
    th, tw = tg.shape; H, W = g.shape
    pe = cv2.bitwise_and(cv2.Canny(tg, 60, 180), (mask * 255).astype(np.uint8))
    ge = cv2.Canny(g, 60, 180)
    best = None
    for d in range(-5, 6):
        b = int(round(ypos)) + y0 + d
        if b < 0 or b + th > H: continue
        roi = ge[b:b + th, :]
        for metric in (cv2.TM_CCOEFF_NORMED, cv2.TM_CCORR_NORMED):
            res = np.nan_to_num(cv2.matchTemplate(roi, pe, metric, mask=mask), nan=-1, posinf=-1, neginf=-1)
            _, mx, _, ml = cv2.minMaxLoc(res)
            if best is None or mx > best["s"]:
                best = {"s": float(mx), "gx": int(ml[0]), "x0": x0, "y0": y0, "bg_w": W}
    return best  # 目标左位移 = gx*scaleX - x0*(sliceW/80)