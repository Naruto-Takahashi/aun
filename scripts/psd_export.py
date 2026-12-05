"""PSD（PSDTool 形式）を、レイヤーごとの PNG と manifest.json に書き出す。

使い方: uv run --with psd-tools python scripts/psd_export.py <in.psd> <out_dir>
実行時はこの PNG を CALayer として重ね、目・口などの差分を切り替える。
レイヤー名の先頭: `!` は必須（常に 1 つ選ぶ／常に表示）、`*` は切り替え候補。
"""
import json
import re
import sys
from pathlib import Path

from psd_tools import PSDImage


def safe(name: str) -> str:
    return re.sub(r"[^0-9A-Za-z_぀-ヿ一-鿿-]+", "_", name).strip("_") or "x"


def walk(layer, out: Path, path: str, counter: list) -> dict:
    was_visible = layer.is_visible()
    node = {
        "name": layer.name,
        "kind": "group" if layer.is_group() else "layer",
        "visible": was_visible,
        "required": layer.name.startswith("!"),
        "choice": layer.name.startswith("*"),
    }
    if layer.is_group():
        node["children"] = [
            walk(c, out, f"{path}/{safe(c.name)}", counter) for c in layer
        ]
    else:
        # 非表示のレイヤーは composite() が空になるので、表示状態にして書き出す
        layer.visible = True
        img = layer.composite()
        if img is not None and layer.width and layer.height:
            counter[0] += 1
            rel = f"{counter[0]:03d}_{safe(layer.name)}.png"
            img.save(out / rel)
            node["png"] = rel
            node["bbox"] = [layer.left, layer.top, layer.width, layer.height]
    return node


def main(src: str, dst: str) -> None:
    psd = PSDImage.open(src)
    out = Path(dst)
    out.mkdir(parents=True, exist_ok=True)
    counter = [0]
    tree = [walk(l, out, safe(l.name), counter) for l in psd]
    manifest = {"size": [psd.width, psd.height], "layers": tree}
    (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=1))
    print(f"{counter[0]} layers -> {out}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
