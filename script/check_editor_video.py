import json
import math
import subprocess
import sys


def probe_frames(video_path):
    cmd = [
        "ffprobe", "-v", "error", "-f", "lavfi",
        "-i", f"movie={video_path},crop=iw:ih*0.2:0:ih*0.8,signalstats",
        "-show_entries", "frame=pts_time:frame_tags=lavfi.signalstats.YAVG",
        "-of", "csv=p=0",
    ]
    out = subprocess.check_output(cmd, text=True).splitlines()
    frames = []
    for idx, line in enumerate(out):
        parts = [p for p in line.strip().split(",") if p]
        if len(parts) >= 2:
            frames.append((idx, float(parts[0]), float(parts[1])))
    return frames


def detect_rises(frames, min_frame=40):
    rises = []
    was_low = False
    for idx, t, y in frames[min_frame:]:
        if not was_low and y < 44.0:
            was_low = True
        elif was_low and y > 54.0:
            start = idx
            while start > min_frame and frames[start - 1][2] > 42.0:
                start -= 1
            rises.append((start, frames[start][1]))
            was_low = False
    return rises


def extract_windows(video_path, windows, out_w=80, out_h=240):
    needed = set()
    for a, b in windows:
        for n in range(a, b + 1):
            needed.add(n)
    sorted_indices = sorted(needed)
    if not sorted_indices:
        return {}, out_w, out_h

    ranges = []
    run_start = sorted_indices[0]
    run_prev = sorted_indices[0]
    for n in sorted_indices[1:]:
        if n == run_prev + 1:
            run_prev = n
        else:
            ranges.append((run_start, run_prev))
            run_start = n
            run_prev = n
    ranges.append((run_start, run_prev))

    expr = "+".join(f"between(n\\,{a}\\,{b})" for a, b in ranges)
    vf = (
        f"select='{expr}',"
        f"setpts=N/60/TB,"
        f"crop=iw*0.88:ih*0.50:iw*0.06:ih*0.16,"
        f"scale={out_w}:{out_h},format=gray"
    )
    cmd = [
        "ffmpeg", "-v", "error", "-i", video_path,
        "-vf", vf, "-fps_mode", "passthrough", "-f", "rawvideo", "pipe:1",
    ]
    raw = subprocess.check_output(cmd, stderr=subprocess.DEVNULL)
    frame_size = out_w * out_h
    count = min(len(sorted_indices), len(raw) // frame_size)
    by_index = {}
    for i in range(count):
        by_index[sorted_indices[i]] = raw[i * frame_size:(i + 1) * frame_size]
    return by_index, out_w, out_h


def analyze_frame(buf, w, h, bands=4):
    hist = [0] * 256
    for b in buf:
        hist[b] += 1
    half = len(buf) // 2
    acc = 0
    bg = 0
    for val, c in enumerate(hist):
        acc += c
        if acc >= half:
            bg = val
            break
    fg_count = 0
    band_w = w // bands
    profiles = [[0.0] * h for _ in range(bands)]
    for r in range(h):
        row_start = r * w
        for bi in range(bands):
            c0 = row_start + bi * band_w
            c1 = c0 + band_w
            s = 0
            for b in buf[c0:c1]:
                d = abs(b - bg)
                if d > 24:
                    fg_count += 1
                    s += d
            profiles[bi][r] = s / band_w
    return fg_count / len(buf), profiles


def best_vertical_shift(p1, p2, max_shift=44):
    bands = len(p1)
    h = len(p1[0])
    lo = max_shift
    hi = h - max_shift
    n1 = 0.0
    for bi in range(bands):
        col = p1[bi]
        for r in range(lo, hi):
            v = col[r]
            n1 += v * v
    if n1 <= 1e-6:
        return 0, 0.0

    best_s = 0
    best_score = -1.0
    best_adj = -1.0
    for s in range(-max_shift, max_shift + 1):
        dot = 0.0
        n2 = 0.0
        for bi in range(bands):
            c1 = p1[bi]
            c2 = p2[bi]
            for r in range(lo, hi):
                a = c1[r]
                b = c2[r + s]
                dot += a * b
                n2 += b * b
        score = dot / math.sqrt(n1 * n2) if n2 > 1e-6 else 0.0
        adj = score - 0.0016 * abs(s)
        if adj > best_adj:
            best_adj = adj
            best_score = score
            best_s = s
    return best_s, best_score


def check_video(video_path):
    frames = probe_frames(video_path)
    if len(frames) < 50:
        return {"ok": False, "error": f"Too few frames ({len(frames)})", "rises": []}
    rises = detect_rises(frames)
    if not rises:
        return {"ok": False, "error": "No keyboard rise transitions detected", "rises": []}

    pre_pad = 10
    post_pad = 26
    windows = [
        (max(0, start_f - pre_pad), min(len(frames) - 1, start_f + post_pad))
        for start_f, _ in rises
    ]
    by_index, w, h = extract_windows(video_path, windows)

    issues = []
    report = []
    for idx, ((start_f, start_t), (a, b)) in enumerate(zip(rises, windows), 1):
        rise_offset = start_f - a
        roi_frames = [by_index[n] for n in range(a, b + 1) if n in by_index]
        if len(roi_frames) < rise_offset + 6:
            continue
        metrics = [analyze_frame(buf, w, h) for buf in roi_frames]
        base_window = metrics[:min(5, len(metrics))]
        baseline_fg = sorted(m[0] for m in base_window)[len(base_window) // 2]
        min_fg = min(m[0] for m in metrics)
        rise_issues = []
        if baseline_fg >= 0.015:
            for k, (fg, _) in enumerate(metrics):
                if fg < baseline_fg * 0.25:
                    rise_issues.append(
                        f"blank-frame at offset {k} (f={a + k}, fg={fg:.4f} vs base={baseline_fg:.4f})"
                    )

        motion_start = max(1, rise_offset - 2)
        cum = 0
        min_cum = 0
        max_rebound = 0
        max_down_step = 0
        max_abs_step = 0
        shifts = []
        for k in range(motion_start, len(metrics)):
            fg_prev, p1 = metrics[k - 1]
            fg_curr, p2 = metrics[k]
            if fg_prev < 0.01 or fg_curr < 0.01:
                shifts.append(0)
                continue
            s, score = best_vertical_shift(p1, p2)
            if score < 0.72:
                shifts.append(0)
                continue
            shifts.append(s)
            cum += s
            if cum < min_cum:
                min_cum = cum
            rebound = cum - min_cum
            if rebound > max_rebound:
                max_rebound = rebound
            if s > max_down_step:
                max_down_step = s
            if abs(s) > max_abs_step:
                max_abs_step = abs(s)

        if max_down_step >= 7:
            rise_issues.append(f"downward-jump step=+{max_down_step}px shifts={shifts}")
        if max_rebound >= 9:
            rise_issues.append(f"ping-pong rebound=+{max_rebound}px shifts={shifts}")
        if max_abs_step >= 43:
            rise_issues.append(f"single-frame-teleport step={max_abs_step}px shifts={shifts}")

        entry = {
            "rise": idx,
            "start_frame": start_f,
            "start_time": round(start_t, 3),
            "baseline_fg": round(baseline_fg, 4),
            "min_fg": round(min_fg, 4),
            "total_shift": cum,
            "max_down_step": max_down_step,
            "max_rebound": max_rebound,
            "max_abs_step": max_abs_step,
            "issues": rise_issues,
        }
        report.append(entry)
        for item in rise_issues:
            issues.append(f"rise #{idx} (f={start_f}, t={start_t:.2f}s): {item}")

    return {"ok": len(issues) == 0, "issues": issues, "rises": report}


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.stderr.write("usage: check_editor_video.py <video.mp4>\n")
        sys.exit(2)
    result = check_video(sys.argv[1])
    print(json.dumps(result, indent=2))
    sys.exit(0 if result["ok"] else 1)
