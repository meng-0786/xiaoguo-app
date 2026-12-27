"""Generate the circular chibi launcher icon from design/app_icon_original.webp.

Usage (from the project root):
    python -m pip install pillow
    python scripts/generate_chibi_icon.py
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageOps

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "design" / "app_icon_original.webp"
MASTER = ROOT / "design" / "app_icon_chibi_master.png"
RES = ROOT / "android" / "app" / "src" / "main" / "res"


def circular_avatar() -> Image.Image:
    """Keep the supplied art, gently brighten it and frame it as a round face."""
    with Image.open(SOURCE) as source:
        # 轻微放大脸部、提亮饱和度，让表情更醒目；不重画或替换用户提供的图。
        square = ImageOps.fit(
            source.convert("RGB"),
            (1024, 1024),
            method=Image.Resampling.LANCZOS,
            centering=(0.5, 0.46),
        )
    square = ImageEnhance.Color(square).enhance(1.16)
    square = ImageEnhance.Brightness(square).enhance(1.055)
    square = ImageEnhance.Contrast(square).enhance(1.025)
    mask = Image.new("L", (1024, 1024), 0)
    draw = ImageDraw.Draw(mask)
    draw.ellipse((4, 4, 1020, 1020), fill=255)
    avatar = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    avatar.paste(square, (0, 0), mask)
    # 奶油白细圆环 + 淡粉内环，像圆形头像/徽章，也把原图边缘修得更柔和。
    ring = ImageDraw.Draw(avatar)
    ring.ellipse((5, 5, 1019, 1019), outline=(255, 247, 244, 235), width=22)
    ring.ellipse((28, 28, 996, 996), outline=(255, 214, 211, 175), width=8)
    return avatar


def legacy_sizes(avatar: Image.Image) -> None:
    for folder, size in {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }.items():
        out = RES / folder / "ic_launcher.png"
        avatar.resize((size, size), Image.Resampling.LANCZOS).save(out, optimize=True)


def adaptive_sets(avatar: Image.Image) -> None:
    # Adaptive foreground: transparent outside a round badge, with a soft shadow.
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse(
        (177, 191, 847, 861), fill=(102, 51, 61, 84)
    )
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(17)))
    badge = avatar.resize((676, 676), Image.Resampling.LANCZOS)
    canvas.alpha_composite(badge, (174, 174))
    # Themed monochrome keeps the chibi portrait's luminance as tintable alpha.
    gray = ImageOps.grayscale(badge)
    alpha = gray.point(lambda v: 24 + int(v * 0.9))
    mono = Image.new("RGBA", badge.size, (255, 255, 255, 0))
    mono.putalpha(alpha)
    for folder, size in {
        "mipmap-mdpi": 108,
        "mipmap-hdpi": 162,
        "mipmap-xhdpi": 216,
        "mipmap-xxhdpi": 324,
        "mipmap-xxxhdpi": 432,
    }.items():
        fg = canvas.resize((size, size), Image.Resampling.LANCZOS)
        fg.save(RES / folder / "ic_launcher_foreground.png", optimize=True)
        mo = Image.new("RGBA", (size, size), (255, 255, 255, 0))
        tinted = mono.resize((round(size * 676 / 1024), round(size * 676 / 1024)),
                             Image.Resampling.LANCZOS)
        mo.alpha_composite(tinted, (round(size * 174 / 1024), round(size * 174 / 1024)))
        mo.save(RES / folder / "ic_launcher_monochrome.png", optimize=True)


def main() -> None:
    avatar = circular_avatar()
    avatar.save(MASTER, optimize=True)
    legacy_sizes(avatar)
    adaptive_sets(avatar)
    print(f"Generated circular chibi icon from {SOURCE.name}: {MASTER}")


if __name__ == "__main__":
    main()
