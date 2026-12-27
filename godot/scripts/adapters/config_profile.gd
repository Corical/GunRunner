extends "res://scripts/ports/profile_store.gd"
## The profile in a ConfigFile (user://profile.cfg on PC and Android).
## A save is written to a file beside it, read back, and only then put in its place. Being killed at any moment
## leaves at least one whole file: a whole file beside the profile is a save that was stopped before the last move,
## so it is the newer one and load_profile() takes it.

const GLog = preload("res://scripts/log/logger.gd")
const Profile = preload("res://scripts/meta/profile.gd")

const SCHEMA := 1
## The last line of every whole file: a file that was cut off does not end with it.
const LAST_LINE := "schema=%d" % SCHEMA
const BESIDE := ".new"
const ASIDE := ".unreadable-%d"

var path := ""

var _log: GLog
## An unreadable profile could not be moved away: nothing is saved over it.
var _in_the_way := false


func _init(logger: GLog, file_path := "user://profile.cfg") -> void:
	_log = logger
	path = file_path


func load_profile() -> Dictionary:
	refused = false
	_in_the_way = false
	var newer := _read(path + BESIDE)
	if not newer.is_empty():
		_log.warn("profile", "save_finished_late", {"path": path})
		_put_in_place()
		return newer
	if not FileAccess.file_exists(path):
		_log.info("profile", "none_yet", {"path": path})
		return Profile.empty()
	var found := _read(path)
	if not found.is_empty():
		_log.info("profile", "loaded", {"path": path, "runs": found["runs"]})
		return found
	refused = true
	_in_the_way = not _keep_aside()
	return Profile.empty()


func save_profile(p: Dictionary) -> void:
	if _in_the_way and FileAccess.file_exists(path) and not _keep_aside():
		return
	_in_the_way = false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var clean: Dictionary = Profile.sanitize(p)
	var cfg := ConfigFile.new()
	for key: String in clean:
		cfg.set_value("profile", key, clean[key])
	cfg.set_value("file", "schema", SCHEMA)
	var err := cfg.save(path + BESIDE)
	if err != OK or _read(path + BESIDE) != clean:
		_log.warn("profile", "not_saved", {"path": path + BESIDE, "error": err})
		return
	if _put_in_place():
		_log.info("profile", "saved", {"path": path, "runs": clean["runs"]})


## The profile in `file`, {} when there is no whole one of this schema.
func _read(file: String) -> Dictionary:
	if not FileAccess.file_exists(file):
		return {}
	var text := FileAccess.get_file_as_string(file)
	if not text.strip_edges().ends_with("\n" + LAST_LINE):
		return {}
	var cfg := ConfigFile.new()
	if cfg.parse(text) != OK or not cfg.has_section("profile"):
		return {}
	var raw := {}
	for key in cfg.get_section_keys("profile"):
		raw[key] = cfg.get_value("profile", key)
	return Profile.sanitize(raw)


func _put_in_place() -> bool:
	var err := DirAccess.rename_absolute(path + BESIDE, path)
	if err != OK:
		_log.warn("profile", "not_put_in_place", {"path": path, "error": err})
	return err == OK


## Moves the unreadable profile to the first free name beside it.
func _keep_aside() -> bool:
	var number := 1
	while FileAccess.file_exists(path + ASIDE % number):
		number += 1
	var kept := path + ASIDE % number
	var err := DirAccess.rename_absolute(path, kept)
	_log.warn("profile", "refused", {"path": path, "kept_as": kept, "error": err})
	return err == OK
