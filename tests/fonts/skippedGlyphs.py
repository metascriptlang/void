from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.otlLib import builder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import newTable
from fontTools.ttLib.tables import otTables as ot

OUT = "tests/fonts/skippedGlyphs.ttf"
CREATED = 3786825600
GLYPHS = [".notdef", "space", "a", "b", "c", "aAlt", "zwnj", "d", "e"]
CMAP = {0x20: "space", 0x61: "a", 0x62: "b", 0x63: "c", 0x200C: "zwnj", 0x64: "d", 0x65: "e"}
BASE, LIGATURE = 1, 2
CURSIVE = """feature curs {
    lookupflag IgnoreBaseGlyphs RightToLeft;
    pos cursive d <anchor 0 100> <anchor 500 0>;
    pos cursive e <anchor 0 100> <anchor 500 0>;
} curs;"""


def square(size):
    pen = TTGlyphPen(None)
    for at, move in enumerate([(50, 0), (50, size), (size, size), (size, 0)]):
        pen.lineTo(move) if at else pen.moveTo(move)
    pen.closePath()
    return pen.glyph()


def filled(kind, **fields):
    table = kind()
    for name, value in fields.items():
        setattr(table, name, value)
    return table


def classes(kind, members):
    return filled(kind, classDefs=members)


def lookup(kind, subtable):
    return filled(ot.Lookup, LookupType=kind, LookupFlag=0, SubTable=[subtable], SubTableCount=1)


def first_glyph_to_alternate():
    return [filled(ot.SubstLookupRecord, SequenceIndex=0, LookupListIndex=0)]


def names_the_joiner_by_glyph(coverage):
    rule = filled(ot.SubRule, GlyphCount=3, Input=["zwnj", "b"], SubstCount=1,
                  SubstLookupRecord=first_glyph_to_alternate())
    rules = filled(ot.SubRuleSet, SubRule=[rule], SubRuleCount=1)
    return filled(ot.ContextSubst, Format=1, Coverage=coverage, SubRuleSet=[rules], SubRuleSetCount=1)


def names_the_joiner_by_class(coverage):
    rule = filled(ot.ChainSubClassRule, BacktrackGlyphCount=0, Backtrack=[], InputGlyphCount=1, Input=[],
                  LookAheadGlyphCount=2, LookAhead=[1, 2], SubstCount=1,
                  SubstLookupRecord=first_glyph_to_alternate())
    rules = filled(ot.ChainSubClassSet, ChainSubClassRule=[rule], ChainSubClassRuleCount=1)
    return filled(ot.ChainContextSubst, Format=2, Coverage=coverage,
                  BacktrackClassDef=classes(ot.BacktrackClassDef, {"d": 1}),
                  InputClassDef=classes(ot.InputClassDef, {"a": 1}),
                  LookAheadClassDef=classes(ot.LookAheadClassDef, {"zwnj": 1, "c": 2}),
                  ChainSubClassSet=[None, rules], ChainSubClassSetCount=2)


def substitutions(order):
    coverage = builder.buildCoverage(["a"], order)
    lookups = [lookup(1, builder.buildSingleSubstSubtable({"a": "aAlt"})),
               lookup(5, names_the_joiner_by_glyph(coverage)),
               lookup(6, names_the_joiner_by_class(coverage))]
    feature = filled(ot.Feature, FeatureParams=None, LookupListIndex=[1, 2], LookupCount=2)
    record = filled(ot.FeatureRecord, FeatureTag="calt", Feature=feature)
    langsys = filled(ot.DefaultLangSys, ReqFeatureIndex=0xFFFF, FeatureIndex=[0], FeatureCount=1, LookupOrder=None)
    script = filled(ot.Script, DefaultLangSys=langsys, LangSysRecord=[], LangSysCount=0)
    scripts = [filled(ot.ScriptRecord, ScriptTag="DFLT", Script=script)]
    return filled(ot.GSUB, Version=0x00010000,
                  LookupList=filled(ot.LookupList, Lookup=lookups, LookupCount=len(lookups)),
                  FeatureList=filled(ot.FeatureList, FeatureRecord=[record], FeatureCount=1),
                  ScriptList=filled(ot.ScriptList, ScriptRecord=scripts, ScriptCount=1))


def main():
    build = FontBuilder(1000)
    build.setupGlyphOrder(GLYPHS)
    build.setupCharacterMap(CMAP)
    empty = TTGlyphPen(None).glyph()
    build.setupGlyf({g: empty if g in ("space", "zwnj") else square(400 + 20 * i) for i, g in enumerate(GLYPHS)})
    build.setupHorizontalMetrics({g: (500 + 10 * i, 50) for i, g in enumerate(GLYPHS)})
    build.setupHorizontalHeader(ascent=800, descent=-200)
    build.setupOS2()
    build.setupPost()
    build.setupNameTable({"familyName": "Void Skipped Glyphs", "styleName": "Regular"})
    font = build.font
    font["GSUB"] = newTable("GSUB")
    font["GSUB"].table = substitutions(font.getReverseGlyphMap())
    kinds = {"a": BASE, "b": BASE, "c": BASE, "aAlt": BASE, "d": LIGATURE, "e": LIGATURE}
    font["GDEF"] = newTable("GDEF")
    font["GDEF"].table = filled(ot.GDEF, Version=0x00010000, GlyphClassDef=classes(ot.GlyphClassDef, kinds),
                                AttachList=None, LigCaretList=None, MarkAttachClassDef=None)
    addOpenTypeFeaturesFromString(font, CURSIVE, tables=["GPOS"])
    font["head"].created = font["head"].modified = CREATED
    font.save(OUT)


if __name__ == "__main__":
    main()
