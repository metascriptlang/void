import sys
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

OUT = "tests/fonts/"

FACES = [
    ("devanagari", "notoSansDevanagariSubset.ttf", True,
     ["कि हिन्दी क्षत्रिय", "नमस्ते", "विद्यार्थी", "कर्म", "पुस्तकालय", "ज्ञान", "श्रीमान्"]),
    ("thai", "notoSansThaiSubset.ttf", False,
     ["สวัสดี", "ประเทศไทย", "ที่นี่", "ก้า", "น้ำ"]),
    ("arabic", "notoSansArabicSubset.ttf", True,
     ["مرحبا", "السلام عليكم", "لا", "كتاب", "محمد"]),
    ("khmer", "notoSansKhmerSubset.ttf", True,
     ["ខ្ញុំ", "កម្ពុជា", "ស្រុក", "ភាសាខ្មែរ"]),
    ("korean", "notoSansKrSubset.ttf", True,
     ["가족", "각", "한글", "\u1100\u1161\u11a8", "\u1112\u1161\u11ab\u1100\u1173\u11af", "\u1112\u119e\u11ab",
      "\u302e\u302f"]),
    ("myanmar", "notoSansMyanmarSubset.ttf", True,
     ["မြန်မာ", "ကမ္ဘာ့", "အဖွဲ့", "ရင်းနှီးမှုတို့ကို", "အင်္ဂါ", "ကြောက်ရွံ့ခြင်း", "အောင်", "ဦး", "\u1025\u102e"]),
    ("sinhala", "notoSansSinhalaSubset.ttf", True, ["අධ්\u200dයාපන", "ශ්\u200dරී"]),
    ("bengali", "notoSansBengaliSubset.ttf", True,
     ["আবদ্ধ", "অধিকারসম্বলিত", "সে\u200cই", "র্\u200dযা"]),
    ("telugu", "notoSansTeluguSubset.ttf", True, ["పై", "నైతిక", "\u0c46\u0c56"]),
    ("lao", "notoSansLaoSubset.ttf", True, ["ຫວ່າງ"]),
    ("tibetan", "notoSerifTibetanSubset.ttf", True, ["མཐའ་ལ"]),
    ("khmerMarks", "notoSansKhmerMarksSubset.ttf", True, ["តែយ៉ាង", "ធ្វើ", "\u17c1", "ំ៊់ិីឹឺុូ្"]),
    ("urdu", "notoNastaliqUrduSubset.ttf", True, ["ء"]),
]


def build(source, out, pin, samples):
    font = TTFont(source)
    if pin:
        axes = {axis.axisTag for axis in font["fvar"].axes}
        instancer.instantiateVariableFont(
            font, {tag: at for tag, at in (("wght", 400), ("wdth", 100)) if tag in axes}, inplace=True)
    options = subset.Options()
    options.name_IDs = ["*"]
    options.hinting = False
    options.layout_features = ["*"]
    subsetter = subset.Subsetter(options)
    subsetter.populate(text=" ".join(samples))
    subsetter.subset(font)
    font["head"].created = font["head"].modified = 3786825600
    font.save(OUT + out)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("usage: python tests/fonts/complexScripts.py <dir of the google/fonts ofl/notosans* "
                 "files, each saved as its script's name, devanagari.ttf say> [script ...]")
    for key, out, pin, samples in FACES:
        if len(sys.argv) > 2 and key not in sys.argv[2:]:
            continue
        build(f"{sys.argv[1]}/{key}.ttf", out, pin, samples)
