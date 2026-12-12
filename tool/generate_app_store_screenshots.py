#!/usr/bin/env python3
"""Build Navo App Store screenshots without altering source image content."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs" / "Screenshots"
OUT = ROOT / "docs" / "AppStoreScreenshots" / "en-US"
ASSETS = OUT / "backgrounds"
FONT = Path("/System/Library/Fonts/SFNS.ttf")

NAMES = [
    "01-chat-list.png",
    "02-conversation.png",
    "03-message-actions.png",
    "04-chat-profile.png",
    "05-moments.png",
]

MOBILE_TITLES = [
    "Find Every Chat Faster",
    "Conversations, Clearly Focused",
    "Translate Messages in Place",
    "Keep Every Detail Close",
    "Catch Up with Moments",
]

MAC_TITLES = [
    "Find Every Chat Faster",
    "Translate Messages in Place",
    "Switch Accounts with Ease",
    "Keep Every Detail Close",
    "Catch Up with Moments",
]


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(FONT), size=size)


def draw_title(canvas: Image.Image, value: str, size: int, y: int) -> None:
    ImageDraw.Draw(canvas).text(
        (canvas.width // 2, y),
        value,
        font=font(size),
        fill="white",
        anchor="ma",
        align="center",
    )


def image_with_shadow(image: Image.Image, shadow: int) -> tuple[Image.Image, tuple[int, int]]:
    """Place the unchanged screenshot directly over a subtle square shadow."""
    card = Image.new(
        "RGBA",
        (image.width + shadow * 2, image.height + shadow * 2),
        (0, 0, 0, 0),
    )
    shadow_layer = Image.new("RGBA", card.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow_layer).rectangle(
        (shadow, shadow, shadow + image.width, shadow + image.height),
        fill=(11, 28, 72, 95),
    )
    card.alpha_composite(
        shadow_layer.filter(ImageFilter.GaussianBlur(max(1, shadow // 2)))
    )
    content_offset = (shadow, shadow // 2)
    card.alpha_composite(image.convert("RGBA"), content_offset)
    return card, content_offset


def compose(source: Image.Image, background: Image.Image,
            output_size: tuple[int, int], headline: str,
            landscape: bool) -> tuple[Image.Image, dict]:
    canvas = ImageOps.fit(background.convert("RGB"), output_size,
                          method=Image.Resampling.LANCZOS)
    if landscape:
        draw_title(canvas, headline, 88, 72)
        limit, shadow, card_y = (2300, 1310), 44, 315
    elif output_size[0] <= 1400:
        draw_title(canvas, headline, 76, 92)
        limit, shadow, card_y = (1010, output_size[1] - 515), 38, None
    else:
        draw_title(canvas, headline, 96, 78)
        limit, shadow, card_y = (1660, output_size[1] - 485), 38, None

    fitted = ImageOps.contain(source.convert("RGB"), limit, method=Image.Resampling.LANCZOS)
    card, content_offset = image_with_shadow(fitted, shadow)
    card_x = (output_size[0] - card.width) // 2
    if card_y is None:
        card_y = output_size[1] - card.height + 18
    canvas.paste(card, (card_x, card_y), card)
    content_position = (card_x + content_offset[0], card_y + content_offset[1])
    return canvas.convert("RGB"), {
        "source_render_size": list(fitted.size),
        "source_render_position": list(content_position),
        "uniform_scale": fitted.width / source.width,
        "source_aspect_ratio": source.width / source.height,
        "render_aspect_ratio": fitted.width / fitted.height,
        "content_clipped": False,
    }


def pngs(folder: Path) -> list[Path]:
    return sorted(path for path in folder.glob("*.png") if path.is_file())


def make_overview(folder: Path, destination: Path, landscape: bool) -> None:
    limit = (520, 330) if landscape else (300, 420)
    thumbnails = []
    for path in sorted(folder.glob("*.png")):
        with Image.open(path) as image:
            thumbnails.append(ImageOps.contain(image.convert("RGB"), limit).copy())
    canvas = Image.new(
        "RGB",
        (sum(image.width for image in thumbnails), max(image.height for image in thumbnails)),
        (30, 30, 35),
    )
    x = 0
    for image in thumbnails:
        canvas.paste(image, (x, 0))
        x += image.width
    canvas.save(destination, "JPEG", quality=92, optimize=True)


def main() -> None:
    source_hashes_before = {
        str(path.relative_to(ROOT)): sha256(path)
        for path in sorted(SOURCE.rglob("*.png"))
    }
    iphone = pngs(SOURCE / "iphone6.9inch")
    ipad = pngs(SOURCE / "ipad13inch")
    mac = pngs(SOURCE / "macos")
    if not iphone and not ipad and not mac:
        raise SystemExit("No source screenshots found")
    if any(len(group) > len(NAMES) for group in (iphone, ipad, mac)):
        raise SystemExit("A source group contains more screenshots than supported filenames")

    portrait_background = Image.open(ASSETS / "navo-gradient-portrait.png").convert("RGB")
    landscape_background = Image.open(ASSETS / "navo-gradient-landscape.png").convert("RGB")

    # Only generated deliverables are cleared. The source and background folders
    # are outside these paths and are never written by this script.
    for folder_name in ("iphone-6.5", "iphone-6.9", "ipad-11", "ipad-13", "mac"):
        folder = OUT / folder_name
        if folder.exists():
            for output in folder.glob("*.png"):
                output.unlink()
    rejected_folder = OUT / "iphone-6.9"
    if rejected_folder.exists() and not any(rejected_folder.iterdir()):
        rejected_folder.rmdir()

    records = []
    jobs = []
    if iphone:
        jobs.append(("iphone-6.5", iphone, (1284, 2778), MOBILE_TITLES, portrait_background, False))
    if ipad:
        jobs.append(("ipad-13", ipad, (2064, 2752), MOBILE_TITLES, portrait_background, False))
    if mac:
        jobs.append(("mac", mac, (2880, 1800), MAC_TITLES, landscape_background, True))
    for folder_name, sources, size, titles, background, is_landscape in jobs:
        folder = OUT / folder_name
        folder.mkdir(parents=True, exist_ok=True)
        for index, source_path in enumerate(sources):
            with Image.open(source_path) as opened:
                source_image = opened.convert("RGB")
            result, transform = compose(
                source_image, background, size, titles[index], is_landscape
            )
            destination = folder / NAMES[index]
            result.save(destination, "PNG", optimize=True)
            records.append({
                "file": str(destination.relative_to(ROOT)),
                "source": str(source_path.relative_to(ROOT)),
                "headline": titles[index],
                "redactions": [],
                "source_crop": None,
                "transform": transform,
            })

    source_hashes_after = {
        str(path.relative_to(ROOT)): sha256(path)
        for path in sorted(SOURCE.rglob("*.png"))
    }
    if source_hashes_before != source_hashes_after:
        raise SystemExit("Source screenshot hashes changed during generation")

    for record in records:
        output = ROOT / record["file"]
        with Image.open(output) as image:
            record.update({
                "width": image.width,
                "height": image.height,
                "mode": image.mode,
                "has_alpha": "A" in image.getbands(),
                "sha256": sha256(output),
            })

    previews = OUT / "previews"
    previews.mkdir(parents=True, exist_ok=True)
    preview_files = []
    for folder_name, _, _, _, _, _ in jobs:
        destination = previews / f"{folder_name}-overview.jpg"
        make_overview(OUT / folder_name, destination, landscape=folder_name == "mac")
        preview_files.append(str(destination.relative_to(ROOT)))

    manifest = {
        "source_files_unchanged": source_hashes_before,
        "source_integrity_verified": source_hashes_before == source_hashes_after,
        "processing_method": "full source image, uniform scaling, gradient background and square shadow only",
        "redaction_method": "none; source screenshots were supplied already sanitized",
        "source_cropping": "none on all platforms",
        "background_style": "smooth Navo blue-cyan-mint gradient without decorative shapes",
        "upload_sets": {
            folder_name: {"size": list(size), "count": len(sources)}
            for folder_name, sources, size, _, _, _ in jobs
        },
        "review_previews_not_for_upload": preview_files,
        "outputs": records,
    }
    (OUT / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    main()
