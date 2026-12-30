@echo off
setlocal EnableDelayedExpansion
chcp 65001 >nul
title SubTube Cloud Worker

echo ==================================================
echo   SUBTUBE CLOUD WORKER (Tu dong cai dat + chay)
echo ==================================================
echo.

set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -Raw -Encoding UTF8 $env:SELF; $m = '#__PY_START__'; $i = $c.IndexOf($m); if ($i -lt 0) { exit 1 }; $py = $c.Substring($i + $m.Length).TrimStart([char]13, [char]10); [IO.File]::WriteAllText(($env:TEMP + '\cloud_worker.py'), $py, (New-Object System.Text.UTF8Encoding($false)))"
if errorlevel 1 (
    echo Loi: Khong trich xuat duoc script Python.
    pause
    exit /b 1
)

set "PATH=%LOCALAPPDATA%\Programs\Python\Python311;%LOCALAPPDATA%\Programs\Python\Python311\Scripts;C:\Program Files\Python311;C:\Program Files\Python311\Scripts;C:\Program Files\nodejs;%PATH%"

echo [1/5] Kiem tra Python...
where python >nul 2>&1
if errorlevel 1 (
    winget install -e --id Python.Python.3.11 --silent --accept-package-agreements --accept-source-agreements >nul 2>&1
)
where python >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Invoke-WebRequest -Uri 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe' -OutFile ($env:TEMP + '\py311.exe')"
    "%TEMP%\py311.exe" /quiet InstallAllUsers=0 PrependPath=1 Include_test=0
)
where python >nul 2>&1
if errorlevel 1 (
    echo Loi: Khong cai duoc Python. Hay cai Python 3.11 thu cong.
    pause
    exit /b 1
)

echo [2/5] Kiem tra FFmpeg...
where ffmpeg >nul 2>&1
if errorlevel 1 (
    winget install -e --id Gyan.FFmpeg --silent --accept-package-agreements --accept-source-agreements >nul 2>&1
)
where ffmpeg >nul 2>&1
if errorlevel 1 (
    powershell -NoProfile -Command "Invoke-WebRequest -Uri 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip' -OutFile ($env:TEMP + '\ffmpeg.zip'); Expand-Archive -Path ($env:TEMP + '\ffmpeg.zip') -DestinationPath 'C:\ffmpeg' -Force"
    for /d %%D in (C:\ffmpeg\ffmpeg-*) do set "PATH=%%D\bin;%PATH%"
)

echo [3/5] Kiem tra Node.js...
where node >nul 2>&1
if errorlevel 1 (
    winget install -e --id OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements >nul 2>&1
)

echo [4/5] Cai/cap nhat thu vien Python...
python -m pip install --upgrade pip --quiet
python -m pip install --quiet faster-whisper pypinyin PyGithub requests openai python-dotenv
python -m pip install --quiet -U --pre "yt-dlp[default]"
python -m pip install --quiet nvidia-cublas-cu12 nvidia-cudnn-cu12

echo.
echo [5/5] Bat dau xu ly video...
echo.
python "%TEMP%\cloud_worker.py" %*
set "EXIT_CODE=%ERRORLEVEL%"
del /f /q "%TEMP%\cloud_worker.py" >nul 2>&1

echo.
echo ==================================================
echo Da ket thuc (Ma thoat: %EXIT_CODE%)
echo NHO: Thu hoi token GitHub phu va RELEASE may ao ngay!
echo ==================================================
pause
exit /b %EXIT_CODE%

#__PY_START__
# -*- coding: utf-8 -*-
import os
import sys
import re
import json
import math
import glob
import site
import uuid
import base64
import getpass
import shutil
import tempfile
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


def load_whisper_model():
    if os.getenv("FORCE_CPU") != "1":
        try:
            print("Thu khoi tao Whisper tren GPU (CUDA) voi large-v3-turbo...")
            return WhisperModel("large-v3-turbo", device="cuda", compute_type="float16")
        except Exception as e:
            print("GPU/Model loi, thu large-v3 tren GPU:", e)
            try:
                return WhisperModel("large-v3", device="cuda", compute_type="float16")
            except Exception as e2:
                print("Khong dung duoc GPU, chuyen sang CPU (base, int8):", e2)
    print("Khoi tao Whisper tren CPU (base, int8)...")
    return WhisperModel("base", device="cpu", compute_type="int8")


def dich_1_cau_qwen(text):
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
        print("Loi dich cau Qwen-MT:", e)
        return "(Loi dich)"


def dich_theo_lo(sentences):
    if not sentences:
        return []
    batch_size = 12
    results = [""] * len(sentences)
    for i in range(0, len(sentences), batch_size):
        batch = sentences[i:i + batch_size]
        joined = "\n".join(batch)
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
            else:
                print(f"Lech dong ({len(lines)}/{len(batch)}), dich le...")
                for j, sent in enumerate(batch):
                    results[i + j] = dich_1_cau_qwen(sent)
        except Exception as e:
            print("Loi dich lo Qwen-MT:", e)
            for j, sent in enumerate(batch):
                results[i + j] = dich_1_cau_qwen(sent)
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
    try:
        release = repo.get_release(RELEASE_TAG)
    except Exception:
        print("Chua co release 'media-storage', tao moi...")
        release = repo.create_git_release(
            tag=RELEASE_TAG,
            name="Media Storage",
            message="Kho luu tru video bai hoc",
            draft=False,
            prerelease=False
        )
    asset_name = os.path.basename(video_path)
    asset = release.upload_asset(path=video_path, name=asset_name, content_type="video/mp4")
    return asset.browser_download_url


def upload_subs_and_list(repo, subs_files, list_data):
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


def process_job(token, url, title, level, description):
    url = normalize_url(url)
    work_dir = tempfile.mkdtemp(prefix="cloud_subtube_")
    try:
        print(f"\n=== BAT DAU: {title} ===")
        print("1/5 Dang tai video...")
        raw_video = os.path.join(work_dir, "raw.mp4")
        ydl_opts = {
            "format": "bestvideo[height<=1080]+bestaudio/bestvideo+bestaudio/best",
            "merge_output_format": "mp4",
            "outtmpl": raw_video,
            "quiet": True,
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
                print("Dung cookies:", ck)
                break
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            ydl.download([url])

        print("2/5 Dang nhan dien giong noi...")
        model = load_whisper_model()
        segments, _ = model.transcribe(raw_video, language="zh", word_timestamps=True)

        raw_subs = []
        for seg in segments:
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

        print("3/5 Dang dich bang Qwen-MT...")
        vi_sentences = dich_theo_lo([s["text_zh"] for s in raw_subs])
        for i, s in enumerate(raw_subs):
            s["vietnamese"] = vi_sentences[i]

        print("4/5 Dang cat video 720p & phu de...")
        total_dur = max((s["end"] for s in raw_subs), default=0)
        num_parts = max(1, math.ceil(total_dur / PART_DURATION))
        series_id = f"series_{uuid.uuid4().hex[:6]}"

        g = Github(auth=Auth.Token(token), timeout=180)
        repo = g.get_repo(GITHUB_REPO)

        existing_list = fetch_existing_list(repo)
        parts_for_list = []
        subs_to_upload = []

        for i in range(num_parts):
            p_start = i * PART_DURATION
            p_end = min((i + 1) * PART_DURATION, total_dur)
            dur = p_end - p_start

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

            print(f"5/5 Dang up phan {i+1}/{num_parts}...")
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
        print(f"=== HOAN TAT: {title} ===")
    finally:
        shutil.rmtree(work_dir, ignore_errors=True)


def main():
    global qwen_client

    token = os.getenv("GITHUB_TOKEN", "").strip()
    if not token:
        token = getpass.getpass("Nhap GitHub Token phu: ").strip()
    if not token:
        print("LOI: Thieu GitHub Token.")
        sys.exit(1)

    dash_key = os.getenv("DASHSCOPE_API_KEY", "").strip()
    if not dash_key:
        dash_key = getpass.getpass("Nhap DashScope API Key (Qwen): ").strip()
    if not dash_key:
        print("LOI: Thieu DashScope API Key.")
        sys.exit(1)

    qwen_client = OpenAI(
        api_key=dash_key,
        base_url="https://dashscope-intl.aliyuncs.com/compatible-mode/v1"
    )

    jobs_file = None
    for candidate in ["jobs.txt", os.path.join(os.path.expanduser("~"), "Desktop", "jobs.txt")]:
        if os.path.isfile(candidate):
            jobs_file = candidate
            break

    if jobs_file:
        print("Doc jobs tu:", jobs_file)
        with open(jobs_file, "r", encoding="utf-8") as f:
            lines = [ln.strip() for ln in f if ln.strip() and not ln.strip().startswith("#")]
        for idx, line in enumerate(lines, 1):
            parts = [p.strip() for p in line.split("|")]
            if len(parts) < 2:
                print("Bo qua dong khong hop le:", line)
                continue
            url, title = parts[0], parts[1]
            level = parts[2] if len(parts) > 2 and parts[2] else "So cap"
            desc = parts[3] if len(parts) > 3 else "Video tu dong tao."
            try:
                process_job(token, url, title, level, desc)
            except Exception as e:
                print(f"LOI job {idx} ({title}): {e}")
                import traceback
                traceback.print_exc()
        print("\nHOAN TAT TAT CA CONG VIEC.")
    else:
        url = input("Link video: ").strip()
        title = input("Tieu de: ").strip()
        level = input("Trinh do [So cap]: ").strip() or "So cap"
        desc = input("Mo ta (tuy chon): ").strip()
        process_job(token, url, title, level, desc)


if __name__ == "__main__":
    main()