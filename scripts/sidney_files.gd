extends RefCounted
class_name GK3SidneyFiles

# GK3SidneyFiles — Sidney's file system (gengine SidneyFiles): the files the
# player has scanned in, sorted into directories by type.
#
# The file table is hard-coded in GK3.exe. Sources:
# - Ids, inventory items and the order: the inventory NVCs. Each item's
#   SCANNER action under IN_SIDNEY_ADD_DATA sets SidScanner = id + 1 (INV_ALL.NVC,
#   INV210A.NVC). INV_ALL.NVC also quotes the original sidneyMgr.h for files 10-19.
# - Display names: ESIDNEY.TXT [AddData Screen] ScanItem<id + 1>.
# - Internal names (Sheep DoesSidneyFileExist; the shipped scripts only ask for
#   fileMap / fileParchment1 / fileParchment2): the exe's strings and the
#   sidneyMgr.h comment, otherwise gengine's names.
# - Score events: gengine SidneyFiles::Init (e_sidney_add_*, all in the exe's
#   score table).
# Where gengine's table disagrees with the NVCs (files 9/10's inventory items),
# the NVCs win.

const TYPE_IMAGE := "image"
const TYPE_AUDIO := "audio"
const TYPE_TEXT := "text"
const TYPE_FINGERPRINT := "fingerprint"
const TYPE_LICENSE := "license"
const TYPE_SHAPE := "shape"

# Directory order and their ESIDNEY.TXT [Main Screen] name keys (gengine SidneyFiles::Init).
const DIRECTORIES := [
	[TYPE_IMAGE, "ImageDir"],
	[TYPE_AUDIO, "AudioDir"],
	[TYPE_TEXT, "TextDir"],
	[TYPE_FINGERPRINT, "FingerDir"],
	[TYPE_LICENSE, "LicenseDir"],
	[TYPE_SHAPE, "ShapeDir"],
]

# id -> [type, internal name, inventory item, score event]
const FILES := {
	0: [TYPE_FINGERPRINT, "fileAbbePrint", "ABBE_FINGERPRINT", "e_sidney_add_fingerprint_abbe"],
	1: [TYPE_FINGERPRINT, "fileBuchelliPrint", "BUCHELLIS_FINGERPRINT", "e_sidney_add_fingerprint_buchelli"],
	2: [TYPE_FINGERPRINT, "fileButhanePrint", "BUTHANES_FINGERPRINT", "e_sidney_add_fingerprint_buthane"],
	3: [TYPE_FINGERPRINT, "fileEstellePrint", "ESTELLES_FINGERPRINT", "e_sidney_add_fingerprint_estelle"],
	4: [TYPE_FINGERPRINT, "fileLadyHowardPrint", "HOWARDS_FINGERPRINT", "e_sidney_add_fingerprint_howard"],
	5: [TYPE_FINGERPRINT, "fileMontreauxPrint", "MONTREAUX_FINGERPRINT", "e_sidney_add_fingerprint_montreaux"],
	6: [TYPE_FINGERPRINT, "fileWilkesPrint", "WILKES_FINGERPRINT", "e_sidney_add_fingerprint_wilkes"],
	7: [TYPE_FINGERPRINT, "fileMoselyPrint", "MOSELYS_FINGERPRINT", ""],   # added by the game, not scanned
	8: [TYPE_FINGERPRINT, "fileLarryPrint", "LARRYS_FINGERPRINT", "e_sidney_add_fingerprint_larry"],
	9: [TYPE_FINGERPRINT, "fileBuchWilkFingerprint", "BUCHELLIS_FINGERPRINT_LABELED_WILKES", ""],
	10: [TYPE_FINGERPRINT, "fileWilkBuchFingerprint", "WILKES_FINGERPRINT_LABELED_BUCHELLI", ""],
	11: [TYPE_FINGERPRINT, "fileBlood1Fingerprint", "UNKNOWN_PRINT_1", "e_sidney_add_manuscript_prints_buthane"],
	12: [TYPE_FINGERPRINT, "fileBlood2Fingerprint", "UNKNOWN_PRINT_2", "e_sidney_add_manuscript_prints_mosley"],
	13: [TYPE_FINGERPRINT, "fileBlood3Fingerprint", "UNKNOWN_PRINT_3", "e_sidney_add_manuscript_prints_buchelli"],
	14: [TYPE_FINGERPRINT, "fileBlood4Fingerprint", "UNKNOWN_PRINT_4", ""],
	15: [TYPE_FINGERPRINT, "fileBlood5Fingerprint", "UNKNOWN_PRINT_5", ""],
	16: [TYPE_FINGERPRINT, "fileBlood6Fingerprint", "UNKNOWN_PRINT_6", ""],
	17: [TYPE_FINGERPRINT, "fileLSR1Fingerprint", "GRACE_PRINT_LSR", ""],
	18: [TYPE_FINGERPRINT, "fileLSR2Fingerprint", "ESTELLES_FINGERPRINT_LSR", "e_sidney_add_fingerprint_lsr_unknown"],
	19: [TYPE_IMAGE, "fileMap", "MAP", "e_sidney_add_map"],
	20: [TYPE_IMAGE, "fileParchment1", "PARCHMENT_1", "e_sidney_add_parch1"],
	21: [TYPE_IMAGE, "fileParchment2", "PARCHMENT_2", "e_sidney_add_parch2"],
	22: [TYPE_IMAGE, "filePainting1", "POUSSIN_POSTCARD", "e_sidney_add_postcard_1"],
	23: [TYPE_IMAGE, "filePainting2", "TENIERS_POSTCARD_TEMP", "e_sidney_add_postcard_2"],
	24: [TYPE_IMAGE, "filePainting3", "TENIERS_POSTCARD_NO_TEMP", "e_sidney_add_postcard_3"],
	25: [TYPE_IMAGE, "fileHermNote", "HERM_SYMBOLS", "e_sidney_add_hermetical_symbols_from_serres"],
	26: [TYPE_IMAGE, "fileSUMNote", "I_AM_WORDS", "e_sidney_add_sum_note"],
	27: [TYPE_AUDIO, "fileAbbeTape", "ABBE_TAPE", "e_sidney_add_tape_abbe"],
	28: [TYPE_AUDIO, "fileBuchelliTape", "BUCHELLI_TAPE", "e_sidney_add_tape_buchelli"],
	29: [TYPE_TEXT, "fileArcadiaText", "", ""],
	30: [TYPE_TEXT, "fileTempleOfSolomonText", "", ""],   # unused in the final game
	31: [TYPE_IMAGE, "fileHermeticSymbols", "", ""],      # unused in the final game
	32: [TYPE_LICENSE, "fileBuchelliLicense", "BUCHELLIS_LICENSE", "e_sidney_add_license_buchelli"],
	33: [TYPE_LICENSE, "fileEmilioLicense", "EMILIOS_LICENSE", "e_sidney_add_license_emilio"],
	34: [TYPE_LICENSE, "fileLadyHowardLicense", "HOWARDS_LICENSE", "e_sidney_add_license_howard"],
	35: [TYPE_LICENSE, "fileMoselyLicense", "MOSELYS_LICENSE", "e_sidney_add_license_mosely"],
	36: [TYPE_LICENSE, "fileWilkesLicense", "WILKES_LICENSE", "e_sidney_add_license_wilkes"],
	37: [TYPE_SHAPE, "triangle", "", ""],
	38: [TYPE_SHAPE, "circle", "", ""],
	39: [TYPE_SHAPE, "rectangle", "", ""],
	40: [TYPE_SHAPE, "hexagram", "", ""],
}

var change_score := Callable()   # (score event)
var text_lookup := Callable()    # (section, key) -> String (ESIDNEY.TXT)

var _dirs := {}                  # type -> [ids], sorted
var _analyzed := {}              # id -> true (gengine SidneyFile::hasBeenAnalyzed)


func _init() -> void:
	for d in DIRECTORIES:
		_dirs[d[0]] = []

static func file_type(id: int) -> String:
	return str(FILES[id][0]) if FILES.has(id) else ""

static func file_name(id: int) -> String:
	return str(FILES[id][1]) if FILES.has(id) else ""

static func inventory_item(id: int) -> String:
	return str(FILES[id][2]) if FILES.has(id) else ""

static func max_id() -> int:
	return FILES.size() - 1

# Adds a scanned file; false if unknown or already there. Scores its event.
func add_file(id: int) -> bool:
	if not FILES.has(id) or has_file(id):
		return false
	var list: Array = _dirs[file_type(id)]
	list.append(id)
	list.sort()
	var score := str(FILES[id][3])
	if score != "" and change_score.is_valid():
		change_score.call(score)
	return true

func has_file(id: int) -> bool:
	return FILES.has(id) and (_dirs[file_type(id)] as Array).has(id)

# Sheep DoesSidneyFileExist (case-insensitive internal name).
func has_file_named(name: String) -> bool:
	for id in FILES:
		if file_name(id).nocasecmp_to(name) == 0:
			return has_file(id)
	return false

func has_file_of_type(type: String) -> bool:
	return not (_dirs.get(type, []) as Array).is_empty()

func files_of_type(type: String) -> Array:
	return (_dirs.get(type, []) as Array).duplicate()

func is_empty() -> bool:
	for type in _dirs:
		if not (_dirs[type] as Array).is_empty():
			return false
	return true

func set_analyzed(id: int) -> void:
	_analyzed[id] = true

func is_analyzed(id: int) -> bool:
	return _analyzed.has(id)

# ESIDNEY.TXT [AddData Screen] ScanItem<id + 1>.
func display_name(id: int) -> String:
	var text := str(text_lookup.call("AddData Screen", "ScanItem%d" % (id + 1))) if text_lookup.is_valid() else ""
	return text if text != "" else file_name(id)

func get_state() -> Dictionary:
	return { "dirs": _dirs.duplicate(true), "analyzed": _analyzed.keys() }

func set_state(state: Dictionary) -> void:
	_init()
	var dirs: Dictionary = state.get("dirs", {})
	for type in dirs:
		if _dirs.has(type):
			for id in dirs[type]:
				if FILES.has(int(id)) and file_type(int(id)) == type and not (_dirs[type] as Array).has(int(id)):
					(_dirs[type] as Array).append(int(id))
			(_dirs[type] as Array).sort()
	_analyzed.clear()
	for id in state.get("analyzed", []):
		_analyzed[int(id)] = true

# ESIDNEY.TXT-style sections: [Section] / Key = Value ("\n" escapes unescaped).
# gengine Localizer: ';' lines are comments; one key/value per line.
static func parse_text(text: String) -> Dictionary:
	var sections := {}
	var current := ""
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("//"):
			continue
		if line.begins_with("["):
			var close := line.find("]")
			current = (line.substr(1, close - 1) if close > 0 else line.substr(1)).strip_edges().to_lower()
			if not sections.has(current):
				sections[current] = {}
			continue
		var eq := line.find("=")
		if eq <= 0 or current == "":
			continue
		var value := line.substr(eq + 1).strip_edges()
		var comment := maxi(value.find(" //"), value.find("\t//"))
		if comment >= 0:
			value = value.substr(0, comment).strip_edges()
		sections[current][line.substr(0, eq).strip_edges().to_lower()] = value.replace("\\n", "\n").replace("\\t", "\t").replace("\\\\", "\\")
	return sections
