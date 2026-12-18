# -*- coding: utf-8 -*-
"""DeepOne 出图字体统一入口。

鸿蒙 Sans SC 三个字重的路径来自 /opt/deepone/fontkit/fonts.json（指向 runtime 内置字体
/usr/share/fonts/truetype/harmonyos/）。字体缺失时回退到系统默认字体（不指定任何具体字体名）。
出图脚本一律通过本模块取字体，不要在脚本里自行写字体路径。
"""
import json
import subprocess
from functools import lru_cache
from pathlib import Path

from PIL import ImageFont

CONFIG_PATH = Path("/opt/deepone/fontkit/fonts.json")
RUNTIME_FONT_DIR = Path("/usr/share/fonts/truetype/harmonyos")
WEIGHTS = ("regular", "medium", "bold")


@lru_cache(maxsize=1)
def _configured_paths():
    """读配置；缺配置、缺字重、文件不存在都不报错，交给系统默认字体兜底。"""
    try:
        data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    except Exception:
        data = {}
    if not isinstance(data, dict):
        data = {}
    paths = {}
    for w in WEIGHTS:
        p = data.get(w) if isinstance(data, dict) else None
        candidates = []
        if isinstance(p, str) and p:
            candidates.append(p)
        candidates.append(str(RUNTIME_FONT_DIR / ("HarmonyOS_Sans_SC_%s.ttf" % w.capitalize())))
        for cand in candidates:
            if Path(cand).is_file():
                paths[w] = cand
                break
    return paths


def _normalize(weight):
    w = str(weight).strip().lower()
    if w not in WEIGHTS:
        raise ValueError("未知字重 %r（仅支持 regular / medium / bold）" % (weight,))
    return w


@lru_cache(maxsize=1)
def _system_default_path():
    """让系统 fontconfig 决定默认 sans-serif 字体；代码里不写具体字体名。"""
    try:
        out = subprocess.run(
            ["fc-match", "-f", "%{file}", "sans-serif"],
            capture_output=True, text=True, timeout=3,
        ).stdout.strip()
        if out and Path(out).is_file():
            return out
    except Exception:
        pass
    return None


def get_path(weight="regular"):
    """返回鸿蒙字体路径；不可用时返回 None（由系统默认字体兜底）。"""
    w = _normalize(weight)
    return _configured_paths().get(w)


def font(weight="regular", size=20):
    """Pillow 字体对象，例如 font("bold", 44)。鸿蒙字体缺失时回退系统默认字体。"""
    w = _normalize(weight)
    p = _configured_paths().get(w)
    if p is not None:
        try:
            return ImageFont.truetype(p, size)
        except Exception:
            pass
    sys_path = _system_default_path()
    if sys_path:
        try:
            return ImageFont.truetype(sys_path, size)
        except Exception:
            pass
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def apply_matplotlib():
    """让 matplotlib 使用鸿蒙字体；缺失时回退系统默认 sans-serif。"""
    import matplotlib
    matplotlib.use("Agg")
    from matplotlib import font_manager as fm
    import matplotlib.pyplot as plt

    paths = _configured_paths()
    family = None
    for key in WEIGHTS:
        p = paths.get(key)
        if not p:
            continue
        try:
            fm.fontManager.addfont(p)
            if key == "regular" and family is None:
                family = fm.FontProperties(fname=p).get_name()
        except Exception:
            pass
    plt.rcParams["font.family"] = family if family else "sans-serif"
    plt.rcParams["axes.unicode_minus"] = False
    return family if family else "sans-serif"
