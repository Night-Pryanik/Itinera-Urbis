# entity_refs.gd
#
# The markup of a link to an entity inside an authored text (a description or a flavor of a
# technology, a building, a profession, an improvement): "[ref:<collection>:<id>]", for
# example "[ref:buildings:hand_mill]" or "[ref:technologies:farming]". The collections are
# the same as the sections of the encyclopedia: resources, products, technologies, buildings,
# improvements, professions.
#
# A reference may carry a label of its own, "[ref:<collection>:<id>|<text>]": the text is
# shown instead of the entity's name. This is how an author writes a noun in the case the
# sentence requires ("ручную мельницу" instead of the nominative "ручная мельница"), because
# the name from the data is always nominal. The label is taken verbatim, so it is not
# translated; it is part of the authored sentence.
#
# One parser serves the two readers of the texts: the encyclopedia (which turns a reference
# into a clickable link) and the data validator (which checks that every reference resolves).
# Both use the same pattern, so a reference the validator accepts is one the encyclopedia can
# draw.
extends RefCounted

const PATTERN := "\\[ref:([a-z_]+):([a-z0-9_]+)(?:\\|([^\\]]*))?\\]"

var _regex: RegEx

func _init():
    _regex = RegEx.new()
    _regex.compile(PATTERN)

# The references in the order they appear in the text: a list of
# {collection, id, label, start, end}. The label is "" when the reference has none.
func parse_refs(text: String) -> Array:
    var out: Array = []
    if text.is_empty():
        return out
    for m in _regex.search_all(text):
        out.append({
            "collection": m.get_string(1),
            "id": m.get_string(2),
            "label": m.get_string(3),
            "start": m.get_start(0),
            "end": m.get_end(0),
        })
    return out
