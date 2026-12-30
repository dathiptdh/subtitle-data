# -*- coding: utf-8 -*-
import os
os.environ["HF_HUB_DISABLE_SYMLINKS_WARNING"] = "1"

import sys
import re
import json
import math
import glob
import site
import time
import uuid
import base64
import getpass
import shutil
import datetime
import tempfile
import threading
import subprocess

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stdin.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

for sp in site.getsitepackages():
    nvidia_dir = os.path.join(sp, "nvidia")
    if os.path.isdir(nvidia_dir):
        for dll_dir in glob.glob(os.path.join(nvidia_dir, "*", "bin")):
            try:
                os.add_dll_directory(dll_dir)
                os.environ["PATH"] = dll_dir + os.pathsep + os.environ.get("PATH", "")
            except Exception:
                pass

import yt_dlp
from faster_whisper import WhisperModel
from pypinyin import pinyin, Style
from openai import OpenAI
from github import Github, Auth, InputGitTreeElement

GITHUB_REPO = os.getenv("GITHUB_REPO", "dathiptdh/subtitle-data")
GITHUB_BRANCH = os.getenv("GITHUB_BRANCH", "main")
RELEASE_TAG = "media-storage"
PART_DURATION = 120
LIST_FILENAME = "danh_sach_bai_hoc.json"

qwen_client = None
CURRENT_STEP = "Khoi dong"


def log(msg):
    ts = datetime.datetime.now().strftime("%H:%M:%S")
    print(f"[{ts}] {msg}", flush=True)


def set_step(msg):
    global CURRENT_STEP
    CURRENT_STEP = msg
    log(msg)


def heartbeat_worker():
    while True:
        time.sleep(30)
        log(f"[HEARTBEAT] Van dang chay - {CURRENT_STEP}")


def format_time(sec):
    try:
        sec = int(sec)
        return f"{sec // 60:02d}:{sec % 60:02d}"
    except Exception:
        return "00:00"


def load_whisper_model():
    if os.getenv("FORCE_CPU") != "1":
        try:
            set_step("Dang tai/khoi tao Whisper large-v3-turbo tren GPU CUDA (lan dau co the mat 1-3 phut)...")
            return WhisperModel("large-v3-turbo", device="cuda", compute_type="float16")
        except Exception as e:
            log(f"GPU large-v3-turbo loi: {e}")
            try:
                set_step("Thu tai Whisper large-v3 tren GPU CUDA...")
                return WhisperModel("large-v3", device="cuda", compute_type="float16")
            except Exception as e2:
                log(f"GPU large-v3 loi: {e2}. Chuyen sang CPU base int8...")
    set_step("Khoi tao Whisper base tren CPU int8...")
    return WhisperModel("base", device="cpu", compute_type="int8")


def dich_1_cau_qwen(text, max_retries=5):
    text = (text or "").strip()
    if not text:
        return ""
    for attempt in range(1, max_retries + 1):
        try:
            completion = qwen_client.chat.completions.create(
                model="qwen-mt-flash",
                messages=[{"role": "user", "content": text}],
                extra_body={
                    "translation_options": {
                        "source_lang": "Chinese",
                        "target_lang": "Vietnamese"
                    }
                }
            )
            return completion.choices[0].message.content.strip()
        except Exception as e:
            err_str = str(e)
            if "429" in err_str or "rate limit" in err_str.lower():
                wait = 5 * attempt
                print(f"    [429] Gioi han toc do, doi {wait}s roi thu lai ({attempt}/{max_retries})...", flush=True)
                time.sleep(wait)
            else:
                print(f"    Loi dich cau Qwen-MT (lan {attempt}/{max_retries}): {e}", flush=True)
                time.sleep(1)
    return "(Loi dich)"


def dich_theo_lo(sentences):
    if not sentences:
        return []
    batch_size = 10  # 10 cau/lo de giu ngu canh va tranh 429
    total = len(sentences)
    results = [""] * total
    total_batches = (total + batch_size - 1) // batch_size

    for b_idx, i in enumerate(range(0, total, batch_size), 1):
        batch = sentences[i:i + batch_size]
        joined = "\n".join([s.strip() for s in batch if s and s.strip()])
        print(f"  [Dich lo] {b_idx}/{total_batches} ({len(batch)} cau, tu {i+1} den {i+len(batch)})...", flush=True)

        translated_ok = False
        for attempt in range(1, 6):
            try:
                completion = qwen_client.chat.completions.create(
                    model="qwen-mt-flash",
                    messages=[{"role": "user", "content": joined}],
                    extra_body={
                        "translation_options": {
                            "source_lang": "Chinese",
                            "target_lang": "Vietnamese"
                        }
                    }
                )
                out = completion.choices[0].message.content.strip()
                lines = [ln.strip() for ln in out.split("\n") if ln.strip()]

                if len(lines) == len(batch):
                    for j, line in enumerate(lines):
                        results[i + j] = line
                    translated_ok = True
                    print(f"    -> OK ({len(lines)} cau)", flush=True)
                else:
                    print(f"    -> Lech dong ({len(lines)}/{len(batch)}), chuyen sang dich tung cau...", flush=True)
                break
            except Exception as e:
                err_str = str(e)
                if "429" in err_str or "rate limit" in err_str.lower():
                    wait = 5 * attempt
                    print(f"    [429] Lo bi gioi han, doi {wait}s roi thu lai ({attempt}/5)...", flush=True)
                    time.sleep(wait)
                else:
                    print(f"    Loi dich lo (lan {attempt}/5): {e}", flush=True)
                    time.sleep(1.5)

        if not translated_ok:
            for j, sent in enumerate(batch):
                results[i + j] = dich_1_cau_qwen(sent)
                time.sleep(0.6)

        # Nghi 0.5s giua cac lo
        time.sleep(0.5)

    return results


def normalize_url(url):
    if "douyin.com" in url and "modal_id=" in url:
        m = re.search(r"modal_id=(\d+)", url)
        if m:
            return f"https://www.douyin.com/video/{m.group(1)}"
    return url


def fetch_existing_list(repo):
    try:
        contents = repo.get_contents(LIST_FILENAME, ref=GITHUB_BRANCH)
        raw = base64.b64decode(contents.content).decode("utf-8")
        data = json.loads(raw)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def upload_video_release(repo, video_path):
    size_mb = os.path.getsize(video_path) / (1024 * 1024)
    asset_name = os.path.basename(video_path)
    set_step(f"Dang upload video {asset_name} ({size_mb:.1f} MB) len GitHub Release...")
    try:
        release = repo.get_release(RELEASE_TAG)
    except Exception:
        log("Chua co release 'media-storage', dang tao moi...")
        release = repo.create_git_release(
            tag=RELEASE_TAG,
            name="Media Storage",
            message="Kho luu tru video bai hoc",
            draft=False,
            prerelease=False
        )
    asset = release.upload_asset(path=video_path, name=asset_name, content_type="video/mp4")
    log(f"  Upload video xong: {asset.browser_download_url}")
    return asset.browser_download_url


def upload_subs_and_list(repo, subs_files, list_data):
    set_step("Dang upload phu de va cap nhat danh_sach_bai_hoc.json len GitHub...")
    ref = repo.get_git_ref(f"heads/{GITHUB_BRANCH}")
    latest_commit = repo.get_git_commit(ref.object.sha)
    base_tree = repo.get_git_tree(latest_commit.tree.sha)

    tree_elements = []
    for remote_path, local_path in subs_files:
        with open(local_path, "rb") as f:
            content = f.read()
        blob = repo.create_git_blob(base64.b64encode(content).decode("utf-8"), "base64")
        tree_elements.append(
            InputGitTreeElement(path=remote_path, mode="100644", type="blob", sha=blob.sha)
        )
        log(f"  Da up blob phu de: {remote_path}")

    list_bytes = json.dumps(list_data, ensure_ascii=False, indent=2).encode("utf-8")
    list_blob = repo.create_git_blob(base64.b64encode(list_bytes).decode("utf-8"), "base64")
    tree_elements.append(
        InputGitTreeElement(path=LIST_FILENAME, mode="100644", type="blob", sha=list_blob.sha)
    )

    new_tree = repo.create_git_tree(tree_elements, base_tree=base_tree)
    new_commit = repo.create_git_commit(
        message="Upload phu de va cap nhat danh sach bai hoc",
        tree=new_tree,
        parents=[latest_commit]
    )
    ref.edit(new_commit.sha, force=True)
    log("  Da cap nhat danh_sach_bai_hoc.json va commit xong.")


def process_job(token, url, title, level, description):
    url = normalize_url(url)
    work_dir = tempfile.mkdtemp(prefix="cloud_subtube_")
    try:
        log("==========================================================")
        log(f"BAT DAU BAI: {title}")
        log("==========================================================")
        set_step("1/5 Dang tai video...")
        raw_video = os.path.join(work_dir, "raw.mp4")

        last_dl = [0.0]
        def yt_progress_hook(d):
            now = time.time()
            if d.get("status") == "downloading":
                if now - last_dl[0] >= 2.0:
                    last_dl[0] = now
                    pct = d.get("_percent_str", "").strip()
                    spd = d.get("_speed_str", "").strip()
                    eta = d.get("_eta_str", "").strip()
                    log(f"  [Tai video] {pct} | Toc do: {spd} | Con lai: {eta}")
            elif d.get("status") == "finished":
                log("  [Tai video] Da tai xong, dang ghep am thanh + hinh...")

        ydl_opts = {
            "format": "bestvideo[height<=1080]+bestaudio/bestvideo+bestaudio/best",
            "merge_output_format": "mp4",
            "outtmpl": raw_video,
            "quiet": True,
            "no_warnings": True,
            "progress_hooks": [yt_progress_hook],
            "extractor_args": {
                "youtube": {
                    "player_client": ["default", "android", "web_safari", "ios"]
                }
            },
            "js_runtimes": {"node": {}}
        }
        for ck in ["cookies.txt", os.path.join(os.path.expanduser("~"), "Desktop", "cookies.txt")]:
            if os.path.exists(ck):
                ydl_opts["cookiefile"] = ck
                log(f"Dung cookies: {ck}")
                break

        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            ydl.download([url])

        set_step("2/5 Dang nhan dien giong noi (Faster-Whisper)...")
        model = load_whisper_model()
        set_step("Model Whisper san sang. Bat dau transcribe...")
        segments, info = model.transcribe(raw_video, language="zh", word_timestamps=True)

        total_dur = getattr(info, "duration", 0) or 0
        log(f"Thoi luong video: {format_time(total_dur)}")

        raw_subs = []
        last_seg_log = time.time()

        for idx, seg in enumerate(segments, 1):
            words_data = []
            if seg.words:
                for w in seg.words:
                    wt = w.word.strip()
                    if not wt:
                        continue
                    py_str = " ".join([p[0] for p in pinyin(wt, style=Style.TONE)])
                    words_data.append({
                        "word": wt,
                        "pinyin": py_str,
                        "start": round(w.start, 2),
                        "end": round(w.end, 2)
                    })
            raw_subs.append({
                "start": round(seg.start, 2),
                "end": round(seg.end, 2),
                "text_zh": seg.text.strip(),
                "words": words_data
            })

            now = time.time()
            if now - last_seg_log >= 3.0 or idx <= 3:
                last_seg_log = now
                pct = (seg.end / total_dur * 100) if total_dur else 0
                log(f"  [Nghe] {format_time(seg.end)}/{format_time(total_dur)} ({pct:.1f}%) - {idx} cau")

        log(f"Nhan dien xong: tong {len(raw_subs)} cau.")

        set_step("3/5 Dang dich sang tieng Viet bang Qwen-MT...")
        vi_sentences = dich_theo_lo([s["text_zh"] for s in raw_subs])
        for i, s in enumerate(raw_subs):
            s["vietnamese"] = vi_sentences[i]

        set_step("4/5 Dang cat video 720p & phu de...")
        total_sub_dur = max((s["end"] for s in raw_subs), default=0)
        num_parts = max(1, math.ceil(total_sub_dur / PART_DURATION))
        series_id = f"series_{uuid.uuid4().hex[:6]}"
        log(f"Se chia thanh {num_parts} phan (series_id={series_id})")

        g = Github(auth=Auth.Token(token), timeout=180)
        repo = g.get_repo(GITHUB_REPO)

        existing_list = fetch_existing_list(repo)
        parts_for_list = []
        subs_to_upload = []

        for i in range(num_parts):
            p_start = i * PART_DURATION
            p_end = min((i + 1) * PART_DURATION, total_sub_dur)
            dur = p_end - p_start
            set_step(f"4/5 Dang cat phan {i+1}/{num_parts} ({format_time(p_start)} -> {format_time(p_end)})...")

            vid_out = os.path.join(work_dir, f"video_{series_id}_part{i+1}.mp4")
            sub_out = os.path.join(work_dir, f"sub_{series_id}_part{i+1}.json")

            subprocess.run([
                "ffmpeg", "-y", "-ss", str(p_start), "-i", raw_video,
                "-t", str(dur), "-vf", "scale=-2:720",
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "28",
                "-c:a", "aac", "-b:a", "128k", vid_out
            ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)

            part_subs = []
            for seg in raw_subs:
                if seg["end"] > p_start and seg["start"] < p_end:
                    new_words = []
                    for w in seg["words"]:
                        if w["end"] > p_start and w["start"] < p_end:
                            new_words.append({
                                "word": w["word"],
                                "pinyin": w["pinyin"],
                                "start": round(max(0, w["start"] - p_start), 2),
                                "end": round(min(dur, w["end"] - p_start), 2)
                            })
                    part_subs.append({
                        "start": round(max(0, seg["start"] - p_start), 2),
                        "end": round(min(dur, seg["end"] - p_start), 2),
                        "vietnamese": seg["vietnamese"],
                        "words": new_words
                    })

            with open(sub_out, "w", encoding="utf-8") as f:
                json.dump(part_subs, f, ensure_ascii=False, indent=2)

            set_step(f"5/5 Dang upload phan {i+1}/{num_parts} len GitHub...")
            video_url = upload_video_release(repo, vid_out)
            sub_remote = f"subs/{series_id}/sub_part{i+1}.json"
            subs_to_upload.append((sub_remote, sub_out))

            base_raw = f"https://raw.githubusercontent.com/{GITHUB_REPO}/{GITHUB_BRANCH}"
            mins, secs = int(dur // 60), int(dur % 60)
            parts_for_list.append({
                "id": int(uuid.uuid4().hex[:6], 16),
                "title": f"Phan {i+1}",
                "duration": f"{mins:02d}:{secs:02d}",
                "audioUrl": video_url,
                "subUrl": f"{base_raw}/{sub_remote}"
            })

        new_series = {
            "seriesId": series_id,
            "title": title,
            "author": "Hoc Tieng Trung",
            "level": level,
            "views": "1",
            "thumbnailUrl": "",
            "description": description,
            "parts": parts_for_list
        }
        existing_list.insert(0, new_series)
        upload_subs_and_list(repo, subs_to_upload, existing_list)
        log(f"=== HOAN TAT BAI: {title} ===")
    finally:
        shutil.rmtree(work_dir, ignore_errors=True)


def mask_key(k):
    if not k:
        return "(rong)"
    if len(k) <= 10:
        return "*" * len(k) + f" (dai {len(k)})"
    return k[:6] + "..." + k[-4:] + f" (dai {len(k)})"


def main():
    global qwen_client
    threading.Thread(target=heartbeat_worker, daemon=True).start()

    # Dùng input() thay vì getpass để dán được trong CMD Windows
    token = os.getenv("GITHUB_TOKEN", "").strip()
    if not token:
        token = input("Nhap GitHub Token phu (se hien chu khi dan): ").strip()

    dash_key = os.getenv("DASHSCOPE_API_KEY", "").strip()
    if not dash_key:
        dash_key = input("Nhap DashScope API Key (sk-..., se hien chu khi dan): ").strip()

    print("Token GitHub nhan duoc:", mask_key(token))
    print("DashScope Key nhan duoc:", mask_key(dash_key))

    if not token:
        log("LOI: Thieu GitHub Token.")
        sys.exit(1)
    if not dash_key.startswith("sk-"):
        log("LOI: DashScope Key phai bat dau bang 'sk-'. Dung lai tranh bi 400.")
        sys.exit(1)

    qwen_client = OpenAI(
        api_key=dash_key,
        base_url="https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
    )

    # Test thu 1 cau truoc khi tai video de chac chan key + model hoat dong
    log("Dang test ket noi Qwen-MT...")
    try:
        r = qwen_client.chat.completions.create(
            model="qwen-mt-flash",
            messages=[{"role": "user", "content": "你好"}],
            extra_body={
                "translation_options": {
                    "source_lang": "Chinese",
                    "target_lang": "Vietnamese"
                }
            }
        )
        log(f"Test Qwen-MT OK: {r.choices[0].message.content.strip()}")
    except Exception as e:
        log(f"LOI test Qwen-MT: {e}")
        sys.exit(1)

    # Phan doc jobs.txt giu nguyen nhu cu...

    jobs_file = None
    for candidate in ["jobs.txt", os.path.join(os.path.expanduser("~"), "Desktop", "jobs.txt")]:
        if os.path.isfile(candidate):
            jobs_file = candidate
            break

    if jobs_file:
        log(f"Doc jobs tu: {jobs_file}")
        with open(jobs_file, "r", encoding="utf-8") as f:
            lines = [ln.strip() for ln in f if ln.strip() and not ln.strip().startswith("#")]
        log(f"Tim thay {len(lines)} video trong jobs.txt")
        for idx, line in enumerate(lines, 1):
            parts = [p.strip() for p in line.split("|")]
            if len(parts) < 2:
                log(f"Bo qua dong {idx} khong hop le: {line}")
                continue
            url, title = parts[0], parts[1]
            level = parts[2] if len(parts) > 2 and parts[2] else "So cap"
            desc = parts[3] if len(parts) > 3 else "Video tu dong tao."
            try:
                process_job(token, url, title, level, desc)
            except Exception as e:
                log(f"LOI job {idx} ({title}): {e}")
                import traceback
                traceback.print_exc()
        log("HOAN TAT TAT CA CONG VIEC.")
    else:
        log("Khong tim thay jobs.txt, chuyen sang nhap tay...")
        url = input("Link video: ").strip()
        title = input("Tieu de: ").strip()
        level = input("Trinh do [So cap]: ").strip() or "So cap"
        desc = input("Mo ta (tuy chon): ").strip()
        process_job(token, url, title, level, desc)


if __name__ == "__main__":
    main()