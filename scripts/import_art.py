"""Import the approved design exports in their original archive order."""
from argparse import ArgumentParser
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile
import json
from PIL import Image

root = Path(__file__).resolve().parents[1]
parser = ArgumentParser(description=__doc__)
parser.add_argument("archive", nargs="?", type=Path, help="Path to the original slices ZIP")
archive = parser.parse_args().archive
if archive is None:
    design_dir = root.parent / "UI设计图" / "生活灵感社交"
    candidates = sorted(design_dir.glob("*_slices.zip")) or sorted(root.glob("*_slices.zip"))
    if len(candidates) != 1:
        parser.error("Pass the path to the original slices ZIP.")
    archive = candidates[0]
slices = ZipFile(archive)
entries = slices.namelist()
catalog = root / "Kili/Assets.xcassets"
catalog.mkdir(exist_ok=True)
info = {"author": "xcode", "version": 1}
(catalog / "Contents.json").write_text(json.dumps({"info": info}))

def image(number, scale):
    return Image.open(BytesIO(slices.read(entries[(number - 1) * 3 + scale - 1])))

def export(name, number, box=None):
    directory = catalog / (name + ".imageset")
    directory.mkdir(exist_ok=True)
    images = []
    for scale in (1, 2, 3):
        im = image(number, scale)
        if box:
            im = im.crop(tuple(round(v * scale) for v in box))
        filename = f"art-{scale}.png"
        im.save(directory / filename)
        images.append(dict(idiom="universal", scale=f"{scale}x", filename=filename))
    (directory / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2))

sources = {
    "Pastel":10, "Back":2, "GridPlay":3, "Remove":8, "WalletStack":12,
    "Coin":14, "Pill":15, "PersonAdd":41, "Unblock":46, "Blocked":52,
    "Privacy":53, "Document":54, "DeletePink":55, "Contact":56, "RemovePink":59,
    "PhotoArt":60, "Edit":65, "MoreLight":81, "BackLight":89, "Brush":93,
    "More":101, "Paper":102, "VideoCall":103, "SendArrow":104,
    "Flip":106, "Camera":107, "Speaker":108, "Mic":109, "FlipOff":110,
    "CameraOff":111, "SpeakerOff":112, "MicOff":113, "Phone":114,
    "Requests":117, "Search":118, "TrashRed":124, "CloseLight":135,
    "Create":172, "Liked":173, "Pause":174, "Mute":175, "Play":176,
    "Sound":177, "Like":178, "Comment":179, "Forward":180, "Info":181,
    "ShareTo":183, "CommentInfo":189, "UploadArt":196,
    "DiscoverOn":199, "ProfileOn":200, "HelperOn":201, "MessagesOn":202,
    "DiscoverOff":203, "ProfileOff":204, "HelperOff":205, "MessagesOff":206
}
for name, number in sources.items():
    export(name, number)
export("ProfileShortcutHeading", 70)
for name, number in [("SavedArt", 71), ("PostsArt", 72), ("SettingsArt", 73)]:
    export(name, number)
export("WelcomeCollage",207,(42,260,354,584))
export("HelperHeader",128)
for name,box in [("Mood",(74,355,126,403)),("Sleep",(260,354,319,405)),
                 ("Advice",(75,500,124,554)),("Inspire",(260,500,316,554))]:
    export(name,138,box)
export("BrandMark",209)
export("LaunchMark",1,(143,370,247,474))
icons = catalog / "AppIcon.appiconset"
icons.mkdir(exist_ok=True)
image(209,1).convert("RGB").resize((1024,1024),Image.Resampling.LANCZOS).save(icons/"Kili.png")
(icons/"Contents.json").write_text(json.dumps({"images":[{"idiom":"universal","platform":"ios","size":"1024x1024","filename":"Kili.png"}],"info":info},indent=2))

