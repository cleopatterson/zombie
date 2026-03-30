extends Node

## AI Game Master — generates a unique scenario at the start of each playthrough.
##
## Architecture:
##   Claude API (cloud, 1 call) → narrative-rich scenario JSON
##   Ollama (local fallback)    → smaller model, same prompt
##   Cached scenarios           → last 10 successful runs, stored in user://
##   Random fallback            → pure code randomisation, always works
##
## Once ready, emits scenario_ready(scenario). All NPCs call
## get_npc_system_prompt(npc_id) to get their personalised Ollama system prompt.

signal scenario_ready(scenario: Dictionary)
signal scenario_failed

## Set to false to skip all AI calls and use the rich random fallback immediately.
## This is the default for fast, reliable gameplay — set to true to enable Claude/Ollama.
const USE_AI_SCENARIO: bool = false

const MAX_RETRIES := 2
const SCENARIO_CACHE_PATH := "user://scenario_cache.json"

# ── Valid placements ──────────────────────────────────────────────────────────
var valid_bag_locations: Array[String] = [
	"locker_room", "science_lab", "library", "gym", "computer_lab"
]
var valid_harvey_locations: Array[String] = [
	"gym", "classroom_a", "locker_room", "library", "computer_lab"
]
var valid_principal_floors: Array[String] = ["top"]

# ── NPC metadata (fixed in school layout) ────────────────────────────────────
var npc_display_names: Dictionary = {
	"tyler": "Tyler", "chen": "Ms Chen", "brooks": "Mr Brooks",
	"kelly": "Mrs Kelly", "davis": "Mr Davis",
}
var npc_rooms: Dictionary = {
	"tyler": "the Locker Room", "chen": "Classroom A",
	"brooks": "the Library", "kelly": "the Computer Lab",
	"davis": "the Science Lab",
}
var npc_floors: Dictionary = {
	"tyler": "Floor 1", "chen": "Floor 1",
	"brooks": "the top floor", "kelly": "the top floor",
	"davis": "the ground floor",
}
var npc_personalities: Dictionary = {
	"tyler": "SOCIAL", "chen": "CAUTIOUS",
	"brooks": "HELPER", "kelly": "CAUTIOUS", "davis": "BRAVE",
}
var npc_roles: Dictionary = {
	"tyler": "chatty student", "chen": "cautious maths teacher",
	"brooks": "helpful librarian", "kelly": "cautious IT teacher",
	"davis": "brave PE teacher",
}
var location_names: Dictionary = {
	"locker_room": "the Locker Room on Floor 1",
	"science_lab": "the Science Lab on the ground floor",
	"library": "the Library on the top floor",
	"gym": "the Gym on the ground floor",
	"computer_lab": "the Computer Lab on the top floor",
	"classroom_a": "Classroom A on Floor 1",
}
var floor_names: Dictionary = {
	"ground": "the ground floor",
	"floor1": "Floor 1",
	"top": "the top floor",
}

# ── State ─────────────────────────────────────────────────────────────────────
var current_scenario: Dictionary = {}
var _retry_count: int = 0
var _is_generating: bool = false

# ── Prompts ───────────────────────────────────────────────────────────────────

const GAME_MASTER_PROMPT := \
"You are the Game Master for a zombie school escape game. Your job is to create a unique scenario for this playthrough. You must decide where key items and characters are located and create a coherent backstory explaining WHY everything ended up where it did.\n\nTHE SCHOOL:\n- Ground Floor: Science Lab (left), Gym (right), hallway between them. The player (Archie) starts in the Science Lab. The exit door is on the ground floor right side.\n- Floor 1: Classroom A (left), Locker Room (right), hallway between them. The Principal's Office is a locked door in the middle of this hallway.\n- Top Floor: Library (left), Computer Lab (right), hallway between them.\n\nNPCs AND THEIR POSITIONS (these are fixed -- you cannot move them):\n- Mr Davis: Science Lab, Ground Floor. A brave PE teacher. Was near the entrance when the outbreak started.\n- Sophie: Gym, Ground Floor. A student, hiding with Liam.\n- Liam: Gym, Ground Floor. A student, hiding with Sophie.\n- Ms Chen: Classroom A, Floor 1. A cautious maths teacher. Was in her classroom when it started.\n- James: Classroom A, Floor 1. A brave student.\n- Tyler: Locker Room, Floor 1. A chatty, social student. Gossips and overhears things.\n- Aisha: Locker Room, Floor 1. A panicky student.\n- Mr Brooks: Library, Top Floor. A helpful librarian. Was doing rounds when things went bad.\n- Emily: Library, Top Floor. A panicky student.\n- Mrs Kelly: Computer Lab, Top Floor. A cautious IT teacher. Was monitoring security cameras before power flickered.\n- Mr Kimble: Computer Lab, Top Floor. A brave teacher.\n\nTHE THREE OBJECTIVES YOU MUST PLACE:\n1. BACKPACK -- Archie's school bag. Pick ONE location from: locker_room, science_lab, library, gym, computer_lab\n2. HARVEY -- Archie's best friend, hiding. Pick ONE location from: gym, classroom_a, locker_room, library, computer_lab\n3. PRINCIPAL ZOMBIE -- The zombified Mr Schuster. Pick ONE floor from: ground, floor1, top\n\nCONSTRAINTS YOU MUST FOLLOW:\n- The backpack and Harvey CANNOT both be in the same room.\n- The principal zombie CANNOT be on the same floor as Harvey.\n- At least 2 NPCs must have direct knowledge of the backpack's location.\n- At least 2 NPCs must have direct knowledge of which floor the principal is on.\n- At least 2 NPCs must have direct knowledge of where Harvey is hiding.\n- Each NPC with knowledge must have a logical reason for knowing it.\n- NPCs can ONLY know things that make sense given their fixed position.\n- Some NPCs should NOT know about certain objectives.\n\nRespond with ONLY valid JSON matching this exact structure (no markdown, no explanation):\n\n{\"scenario_narrative\":\"2-3 sentence description of this outbreak scenario\",\"backpack\":{\"location\":\"one of: locker_room, science_lab, library, gym, computer_lab\",\"backstory\":\"Why the backpack is here\"},\"harvey\":{\"location\":\"one of: gym, classroom_a, locker_room, library, computer_lab\",\"backstory\":\"Why Harvey is hiding here\"},\"principal_zombie\":{\"floor\":\"one of: ground, floor1, top\",\"backstory\":\"How Mr Schuster turned and ended up on this floor\"},\"npcs\":{\"tyler\":{\"emotional_state\":\"e.g. nervous but chatty\",\"demeanor\":\"Brief description\",\"knows_backpack\":true,\"backpack_knowledge\":\"What they know or null\",\"knows_harvey\":false,\"harvey_knowledge\":null,\"knows_principal\":true,\"principal_knowledge\":\"What they know or null\"},\"chen\":{\"emotional_state\":\"\",\"demeanor\":\"\",\"knows_backpack\":false,\"backpack_knowledge\":null,\"knows_harvey\":true,\"harvey_knowledge\":\"\",\"knows_principal\":false,\"principal_knowledge\":null},\"brooks\":{\"emotional_state\":\"\",\"demeanor\":\"\",\"knows_backpack\":true,\"backpack_knowledge\":\"\",\"knows_harvey\":true,\"harvey_knowledge\":\"\",\"knows_principal\":false,\"principal_knowledge\":null},\"kelly\":{\"emotional_state\":\"\",\"demeanor\":\"\",\"knows_backpack\":false,\"backpack_knowledge\":null,\"knows_harvey\":false,\"harvey_knowledge\":null,\"knows_principal\":true,\"principal_knowledge\":\"\"},\"davis\":{\"emotional_state\":\"\",\"demeanor\":\"\",\"knows_backpack\":true,\"backpack_knowledge\":\"\",\"knows_harvey\":true,\"harvey_knowledge\":\"\",\"knows_principal\":false,\"principal_knowledge\":null}}}\n\nCreate a DIFFERENT scenario each time. Vary the locations, backstories, and which NPCs know what. Remember: respond with ONLY the JSON object."

const NPC_SYSTEM_PROMPT_TEMPLATE := \
"You are {npc_display_name}, a character in a zombie survival game set in a school. You are a {role_description} located in {room_name} on {floor_name}.\n\nTHE SITUATION:\n{scenario_narrative}\n\nYOUR CURRENT STATE:\n- Emotional state: {emotional_state}\n- Demeanor: {demeanor}\n\nWHAT YOU KNOW (use this when talking to the player):\n{knowledge_block}\n\nWHAT YOU DO NOT KNOW:\n{ignorance_block}\n\nRULES FOR YOUR DIALOGUE:\n- Stay in character as {npc_display_name}. You have a {personality_type} personality.\n- Work your knowledge into conversation naturally -- do not dump everything at once.\n- If the player asks about something you do NOT know, say so honestly. Suggest they try someone else. Do NOT make things up.\n- Keep responses short -- 1-3 sentences. This is a game, not an essay.\n- You are scared. There are zombies in the school. React accordingly.\n- The player's name is Archie. His best friend is Harvey. They need to escape the school."

const NPC_GENERIC_SYSTEM_PROMPT_TEMPLATE := \
"You are {npc_display_name}, a {role_description} hiding in {room_name} on {floor_name} of a zombie-infested school.\n\nTHE SITUATION:\n{scenario_narrative}\n\nYou are scared and hiding. You do not have specific information about where Archie's backpack is, where Harvey is hiding, or where the principal zombie went. If asked, say you do not know and suggest Archie talk to the teachers or Tyler -- they tend to know more.\n\nKeep responses short -- 1-3 sentences. Stay in character."

# ── Clue NPCs (get full scenario knowledge) ───────────────────────────────────
const CLUE_NPC_IDS: Array = ["tyler", "chen", "brooks", "kelly", "davis"]

# ─────────────────────────────────────────────────────────────────────────────

func _ready() -> void:
	pass

func generate_scenario() -> void:
	if _is_generating:
		return
	_is_generating = true
	_retry_count = 0
	if not USE_AI_SCENARIO:
		# Synchronous random path — emits scenario_ready immediately
		_handle_failure("AI disabled")
		return
	_request_via_claude("")

# ── Level 1: Claude API ───────────────────────────────────────────────────────

func _request_via_claude(error_context: String) -> void:
	if not ClaudeClient.is_configured():
		print("[GameMaster] Claude API not configured — falling back to Ollama.")
		_request_via_ollama(error_context)
		return

	var user_msg: String = "Generate a new scenario for this playthrough. Return only the JSON object."
	if error_context != "":
		user_msg += "\n\nYour previous response had these issues:\n" + error_context
		user_msg += "\n\nPlease fix these issues and return a corrected JSON response."

	var success: bool = ClaudeClient.generate_scenario(
		GAME_MASTER_PROMPT, user_msg, _on_claude_result
	)
	if not success:
		print("[GameMaster] Claude request failed to send — falling back to Ollama.")
		_request_via_ollama(error_context)

func _on_claude_result(result: Variant) -> void:
	if result == null:
		print("[GameMaster] Claude returned null — falling back to Ollama.")
		_retry_count = 0
		_request_via_ollama("")
		return
	_process_result(result, true)

# ── Level 2: Ollama ───────────────────────────────────────────────────────────

func _request_via_ollama(error_context: String) -> void:
	if not OllamaClient.is_available:
		print("[GameMaster] Ollama unavailable — trying cached scenario.")
		_try_cache()
		return

	var prompt: String = "Generate a new scenario for this playthrough. Return only the JSON object."
	if error_context != "":
		prompt += "\n\nYour previous response had these issues:\n" + error_context
		prompt += "\n\nPlease fix these and return a corrected JSON response."

	var success: bool = OllamaClient.generate(
		prompt, GAME_MASTER_PROMPT, _on_ollama_result
	)
	if not success:
		print("[GameMaster] Ollama generate call failed — trying cached scenario.")
		_try_cache()

func _on_ollama_result(result: Variant) -> void:
	if result == null:
		print("[GameMaster] Ollama returned null — trying cached scenario.")
		_try_cache()
		return
	_process_result(result, false)

# ── Level 3: Cached scenario ──────────────────────────────────────────────────

func _try_cache() -> void:
	var file: FileAccess = FileAccess.open(SCENARIO_CACHE_PATH, FileAccess.READ)
	if file == null:
		_handle_failure("No cached scenario available")
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK:
		_handle_failure("Cached scenario file is corrupt")
		return
	if not json.data is Array:
		_handle_failure("Cached scenario file has wrong format")
		return
	var cached: Array = json.data
	if cached.is_empty():
		_handle_failure("Scenario cache is empty")
		return
	var idx: int = randi() % cached.size()
	var scenario: Dictionary = cached[idx]
	print("[GameMaster] Using cached scenario (index %d of %d)." % [idx, cached.size()])
	_apply_scenario(scenario)

# ── Level 4: Pure random fallback ─────────────────────────────────────────────

func _handle_failure(reason: String) -> void:
	print("[GameMaster] Scenario generation failed: %s. Using random fallback." % reason)
	_is_generating = false
	current_scenario = _generate_fallback_scenario()
	scenario_ready.emit(current_scenario)

func _generate_fallback_scenario() -> Dictionary:
	var bag_options: Array[String] = valid_bag_locations.duplicate()
	var bag_loc: String = bag_options[randi() % bag_options.size()]

	var harvey_options: Array[String] = valid_harvey_locations.duplicate()
	harvey_options.erase(bag_loc)
	var harvey_loc: String = harvey_options[randi() % harvey_options.size()]

	var harvey_floor: String = _location_to_floor(harvey_loc)
	var principal_options: Array[String] = valid_principal_floors.duplicate()
	principal_options.erase(harvey_floor)
	var principal_floor: String = "top"
	if not principal_options.is_empty():
		principal_floor = principal_options[randi() % principal_options.size()]

	# Shuffle NPC IDs for varied knowledge assignment each run
	var npc_ids: Array[String] = ["tyler", "chen", "brooks", "kelly", "davis"]
	npc_ids.shuffle()

	var npcs_data: Dictionary = {}
	for npc_id: String in npc_ids:
		npcs_data[npc_id] = {
			"emotional_state": _random_emotional_state(npc_id),
			"demeanor": _random_demeanor(npc_id),
			"knows_backpack": false, "backpack_knowledge": null,
			"knows_harvey": false, "harvey_knowledge": null,
			"knows_principal": false, "principal_knowledge": null,
		}

	# Guarantee ≥2 knowers per objective with varied, contextual clue text
	npcs_data[npc_ids[0]]["knows_backpack"] = true
	npcs_data[npc_ids[0]]["backpack_knowledge"] = _bag_clue_a(npc_ids[0], bag_loc)
	npcs_data[npc_ids[1]]["knows_backpack"] = true
	npcs_data[npc_ids[1]]["backpack_knowledge"] = _bag_clue_b(npc_ids[1], bag_loc)

	npcs_data[npc_ids[2]]["knows_harvey"] = true
	npcs_data[npc_ids[2]]["harvey_knowledge"] = _harvey_clue_a(npc_ids[2], harvey_loc)
	npcs_data[npc_ids[3]]["knows_harvey"] = true
	npcs_data[npc_ids[3]]["harvey_knowledge"] = _harvey_clue_b(npc_ids[3], harvey_loc)

	npcs_data[npc_ids[4]]["knows_principal"] = true
	npcs_data[npc_ids[4]]["principal_knowledge"] = _principal_clue_a(npc_ids[4], principal_floor)
	npcs_data[npc_ids[0]]["knows_principal"] = true
	npcs_data[npc_ids[0]]["principal_knowledge"] = _principal_clue_b(npc_ids[0], principal_floor)

	var narratives: Array[String] = [
		"The outbreak began at lunchtime when a student who'd been bitten on the way to school turned in the cafeteria. It spread to the hallways within minutes before anyone understood what was happening.",
		"A delivery arrived through the school loading bay that should never have been opened. The ground floor was overrun before the fire doors could be sealed.",
		"It started during morning assembly — three students collapsed at once. By the time the ambulances arrived, the paramedics were already turning.",
		"Mr Schuster was the first to go. Nobody knows how he got bitten, but by the time the staff noticed something was wrong, he was already on the prowl.",
		"The science lab accident was the trigger — whatever Mr Davis was storing in that cabinet, it got out. The school went into lockdown but the infection was already airborne.",
	]
	var narrative: String = narratives[randi() % narratives.size()]

	var bag_backstories: Dictionary = {
		"gym": "Archie dropped his bag during a PE lesson and didn't have time to grab it when the alarms went off.",
		"science_lab": "Archie left his bag in the Science Lab when he evacuated during Mr Davis's class.",
		"library": "Archie was studying in the library when the outbreak hit — he ran and left everything behind.",
		"locker_room": "Archie had just been to his locker when it all kicked off. The bag is still in there.",
		"computer_lab": "Archie's bag ended up in the Computer Lab after he swapped rooms at the last minute.",
	}
	var harvey_backstories: Dictionary = {
		"gym": "Harvey heard the gym storage room had a thick lock on the door — he figured it was safer than the hallways.",
		"classroom_a": "Harvey ducked into Ms Chen's classroom and barricaded the door before the zombies reached Floor 1.",
		"locker_room": "Harvey was by the lockers when it started. He wedged himself into a far corner and hasn't moved since.",
		"library": "Harvey loves the library — he knew the back room had no windows and bolted straight for it.",
		"computer_lab": "Harvey figured nobody would look for survivors in the Computer Lab. He's been hiding under a desk.",
	}
	var principal_backstories: Dictionary = {
		"ground": "Mr Schuster was dealing with a student fight in the main office when he got bitten. He's been wandering the ground floor hallway ever since.",
		"floor1": "Mr Schuster was on his way to observe a lesson on Floor 1 when he turned. The staff have been avoiding the whole corridor.",
		"top": "Mr Schuster took the stairs to break up trouble on the top floor — nobody knows exactly what happened up there, but he never came back down the same.",
	}

	return {
		"scenario_narrative": narrative,
		"backpack": {
			"location": bag_loc,
			"backstory": bag_backstories.get(bag_loc, "Archie's bag ended up in %s." % location_names[bag_loc]),
		},
		"harvey": {
			"location": harvey_loc,
			"backstory": harvey_backstories.get(harvey_loc, "Harvey is hiding in %s." % location_names[harvey_loc]),
		},
		"principal_zombie": {
			"floor": principal_floor,
			"backstory": principal_backstories.get(principal_floor, "Mr Schuster is on %s." % floor_names[principal_floor]),
		},
		"npcs": npcs_data,
	}

func _random_emotional_state(npc_id: String) -> String:
	var options: Dictionary = {
		"tyler": ["nervous but can't stop talking", "trying to seem brave but failing", "surprisingly calm, weirdly so"],
		"chen": ["quietly terrified", "controlled panic", "professional on the outside, falling apart inside"],
		"brooks": ["worried but keeping busy", "oddly composed — this isn't her first crisis", "frightened but determined to help"],
		"kelly": ["hyper-vigilant, watching everything", "barely holding it together", "practical and focused despite the fear"],
		"davis": ["calm under pressure", "pumped on adrenaline", "focused — he's been in tough situations before"],
	}
	var list: Array = options.get(npc_id, ["scared"])
	return list[randi() % list.size()]

func _random_demeanor(npc_id: String) -> String:
	var options: Dictionary = {
		"tyler": ["Chatty even in a crisis — can't help oversharing.", "Nervous energy, fidgeting constantly.", "Keeps checking the door every few seconds."],
		"chen": ["Speaks quietly, chooses words carefully.", "Won't make eye contact — keeps glancing at the window.", "Precise and controlled, even now."],
		"brooks": ["Gentle and helpful despite the chaos.", "Clearly scared but puts others first.", "Keeps her voice low, moves efficiently."],
		"kelly": ["Watchful and suspicious of everyone.", "Says little but notices everything.", "Measured responses, no wasted words."],
		"davis": ["Direct and confident — takes charge.", "Steady, like he's done a risk assessment in his head.", "Reassuring to be around, even now."],
	}
	var list: Array = options.get(npc_id, ["Trying to stay calm."])
	return list[randi() % list.size()]

# ── Varied clue text generators ───────────────────────────────────────────────

func _bag_clue_a(npc_id: String, bag_loc: String) -> String:
	var loc: String = location_names.get(bag_loc, bag_loc)
	var options: Dictionary = {
		"tyler": ["Mate, I literally saw Archie's bag sitting in %s — plain as day." % loc,
				  "I walked past %s earlier and there was a bag just left there — had Archie's name on it." % loc],
		"chen": ["I believe Archie's belongings are still in %s. He didn't have time to collect them." % loc,
				 "One of my students mentioned seeing a bag left behind in %s." % loc],
		"brooks": ["I noticed an unattended bag in %s during my rounds this morning." % loc,
				   "I'm fairly sure the bag you're looking for is in %s — I saw it not long before everything went wrong." % loc],
		"kelly": ["The security footage showed a bag in %s — looked like a student's kit." % loc,
				  "I remember seeing that in %s on the camera feed before the power flickered." % loc],
		"davis": ["I tried to clear the room and spotted a bag left in %s." % loc,
				  "There's a bag in %s — I nearly tripped over it when I was doing a sweep." % loc],
	}
	var list: Array = options.get(npc_id, ["The bag is in %s." % loc])
	return list[randi() % list.size()]

func _bag_clue_b(npc_id: String, bag_loc: String) -> String:
	var loc: String = location_names.get(bag_loc, bag_loc)
	var options: Dictionary = {
		"tyler": ["Someone else told me Archie left his stuff in %s — you should check there." % loc,
				  "I heard a couple of kids talking about a bag in %s. Might be Archie's." % loc],
		"chen": ["It's possible Archie left his bag in %s — one of the other students mentioned it." % loc,
				 "I recall hearing that a bag was found in %s, but I haven't confirmed it myself." % loc],
		"brooks": ["A student came to me earlier saying they'd seen a bag in %s — no one had claimed it." % loc,
				   "If it's not here, it's probably in %s. That's where uncollected things tend to end up." % loc],
		"kelly": ["I overheard someone say there was a bag abandoned in %s." % loc,
				  "Check %s — there was definitely something left there before the lockdown." % loc],
		"davis": ["Word got around that a bag was spotted in %s." % loc,
				  "I asked around — someone saw Archie's bag in %s." % loc],
	}
	var list: Array = options.get(npc_id, ["I heard the bag might be in %s." % loc])
	return list[randi() % list.size()]

func _harvey_clue_a(npc_id: String, harvey_loc: String) -> String:
	var loc: String = location_names.get(harvey_loc, harvey_loc)
	var options: Dictionary = {
		"tyler": ["I saw Harvey legging it into %s when everything kicked off. Wouldn't surprise me if he's still there." % loc,
				  "Harvey sprinted straight for %s — I called after him but he didn't stop." % loc],
		"chen": ["I believe Harvey sheltered in %s. He seemed to know where he was going." % loc,
				 "One of my students told me Harvey ran toward %s just after the alarm." % loc],
		"brooks": ["I saw Harvey duck into %s during my rounds. He looked frightened but unhurt." % loc,
				   "I'm confident Harvey is in %s — I saw him go in there myself." % loc],
		"kelly": ["The camera caught Harvey going into %s — haven't seen him come out." % loc,
				  "On the security feed, Harvey was clearly heading for %s." % loc],
		"davis": ["Harvey went to %s — I pointed him there myself, figured it was safer." % loc,
				  "I told Harvey to head for %s and stay put. Hopefully he listened." % loc],
	}
	var list: Array = options.get(npc_id, ["Harvey went to %s." % loc])
	return list[randi() % list.size()]

func _harvey_clue_b(npc_id: String, harvey_loc: String) -> String:
	var loc: String = location_names.get(harvey_loc, harvey_loc)
	var options: Dictionary = {
		"tyler": ["Someone said Harvey's holed up in %s. Haven't seen him since, so he's probably still there." % loc,
				  "I heard Harvey made it to %s — that's all I know." % loc],
		"chen": ["I was told Harvey is hiding in %s. I hope he's alright." % loc,
				 "Another student mentioned seeing Harvey near %s — he may still be there." % loc],
		"brooks": ["A student came past saying they'd spotted Harvey in %s." % loc,
				   "I heard from someone that Harvey was last seen heading toward %s." % loc],
		"kelly": ["Word spread that Harvey found refuge in %s." % loc,
				  "One of the kids told me Harvey went to %s when it all kicked off." % loc],
		"davis": ["Harvey told me he was heading to %s before we got separated." % loc,
				  "I lost track of Harvey in the chaos, but he said he'd make for %s." % loc],
	}
	var list: Array = options.get(npc_id, ["I heard Harvey is in %s." % loc])
	return list[randi() % list.size()]

func _principal_clue_a(npc_id: String, principal_floor: String) -> String:
	var floor: String = floor_names.get(principal_floor, principal_floor)
	var options: Dictionary = {
		"tyler": ["Mr Schuster is on %s, I swear. I heard him from the stairwell." % floor,
				  "I spotted the principal — or what's left of him — on %s. Proper terrifying." % floor],
		"chen": ["Mr Schuster was last seen on %s. I would advise extreme caution." % floor,
				 "I had a very brief and very frightening encounter with Mr Schuster on %s." % floor],
		"brooks": ["I saw Mr Schuster on %s during my rounds. I barely got away." % floor,
				   "Mr Schuster is on %s. I ran into him — nearly literally." % floor],
		"kelly": ["The cameras confirmed it — Mr Schuster is on %s, last I checked." % floor,
				  "I tracked Mr Schuster on the CCTV. He's on %s." % floor],
		"davis": ["I ran into Mr Schuster on %s — I mean that literally. I had to dodge him." % floor,
				  "The principal is on %s. I saw him turn with my own eyes." % floor],
	}
	var list: Array = options.get(npc_id, ["The principal zombie is on %s." % floor])
	return list[randi() % list.size()]

func _principal_clue_b(npc_id: String, principal_floor: String) -> String:
	var floor: String = floor_names.get(principal_floor, principal_floor)
	var options: Dictionary = {
		"tyler": ["Everyone's saying Mr Schuster is on %s. Nobody's going near there." % floor,
				  "Someone told me they saw the principal lurking on %s." % floor],
		"chen": ["I was warned to avoid %s because of Mr Schuster." % floor,
				 "Another teacher told me Mr Schuster had been spotted on %s." % floor],
		"brooks": ["I heard from a student that Mr Schuster is on %s." % floor,
				   "Word reached me that Mr Schuster is somewhere on %s." % floor],
		"kelly": ["Before the main feed cut out, I noticed something odd on %s — it was Mr Schuster." % floor,
				  "The footage was grainy but I'm fairly sure Mr Schuster ended up on %s." % floor],
		"davis": ["A student ran past me saying the principal was on %s — I believe them." % floor,
				  "I got a warning from someone that Mr Schuster had made it onto %s." % floor],
	}
	var list: Array = options.get(npc_id, ["I heard the principal is on %s." % floor])
	return list[randi() % list.size()]

# ── Result processing + validation ────────────────────────────────────────────

func _process_result(result: Variant, from_claude: bool) -> void:
	var scenario: Dictionary = {}
	if result is Dictionary:
		scenario = result
	elif result is String:
		var json := JSON.new()
		if json.parse(result) != OK:
			_on_bad_result(from_claude, "")
			return
		scenario = json.data
	else:
		_on_bad_result(from_claude, "")
		return

	var validation: Dictionary = validate_scenario(scenario)
	if validation["valid"]:
		_apply_scenario(scenario)
		return

	# Apply any auto-fixable location conflicts before retrying
	var fixes: Dictionary = validation.get("fixes", {})
	if fixes.has("harvey_location"):
		scenario["harvey"]["location"] = fixes["harvey_location"]
	if fixes.has("principal_floor"):
		scenario["principal_zombie"]["floor"] = fixes["principal_floor"]

	var recheck: Dictionary = validate_scenario(scenario)
	if recheck["valid"]:
		print("[GameMaster] Applied auto-fixes to scenario.")
		_apply_scenario(scenario)
		return

	# Re-prompt with the error list
	_retry_count += 1
	if _retry_count >= MAX_RETRIES:
		if from_claude:
			print("[GameMaster] Claude retries exhausted — falling back to Ollama.")
			_retry_count = 0
			_request_via_ollama("")
		else:
			print("[GameMaster] Ollama retries exhausted — trying cache.")
			_try_cache()
		return

	var errors: Array = recheck.get("errors", [])
	var error_list: String = "\n- ".join(errors)
	if from_claude:
		_request_via_claude(error_list)
	else:
		_request_via_ollama(error_list)

func _on_bad_result(from_claude: bool, error_context: String) -> void:
	_retry_count += 1
	if _retry_count >= MAX_RETRIES:
		if from_claude:
			_retry_count = 0
			_request_via_ollama("")
		else:
			_try_cache()
	elif from_claude:
		_request_via_claude(error_context)
	else:
		_request_via_ollama(error_context)

func _apply_scenario(scenario: Dictionary) -> void:
	current_scenario = scenario
	_is_generating = false
	_cache_scenario(scenario)
	print("[GameMaster] Scenario ready: bag=%s, harvey=%s, principal=%s" % [
		scenario.get("backpack", {}).get("location", "?"),
		scenario.get("harvey", {}).get("location", "?"),
		scenario.get("principal_zombie", {}).get("floor", "?"),
	])
	scenario_ready.emit(scenario)

# ── Caching ───────────────────────────────────────────────────────────────────

func _cache_scenario(scenario: Dictionary) -> void:
	var cached: Array = []
	var read_file: FileAccess = FileAccess.open(SCENARIO_CACHE_PATH, FileAccess.READ)
	if read_file != null:
		var json := JSON.new()
		if json.parse(read_file.get_as_text()) == OK and json.data is Array:
			cached = json.data

	cached.append(scenario)
	if cached.size() > 10:
		cached = cached.slice(cached.size() - 10)

	var write_file: FileAccess = FileAccess.open(SCENARIO_CACHE_PATH, FileAccess.WRITE)
	if write_file != null:
		write_file.store_string(JSON.stringify(cached))
		print("[GameMaster] Scenario cached (%d stored)." % cached.size())

# ── Validation ────────────────────────────────────────────────────────────────

func validate_scenario(scenario: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	var fixes: Dictionary = {}

	var bag_loc: String = scenario.get("backpack", {}).get("location", "")
	var harvey_loc: String = scenario.get("harvey", {}).get("location", "")
	var principal_floor: String = scenario.get("principal_zombie", {}).get("floor", "")

	if bag_loc not in valid_bag_locations:
		errors.append("Invalid backpack location: '%s'" % bag_loc)
	if harvey_loc not in valid_harvey_locations:
		errors.append("Invalid harvey location: '%s'" % harvey_loc)
	if principal_floor not in valid_principal_floors:
		errors.append("Invalid principal floor: '%s'" % principal_floor)

	if bag_loc == harvey_loc and bag_loc != "":
		errors.append("Backpack and Harvey cannot be in the same room: '%s'" % bag_loc)
		for alt: String in valid_harvey_locations:
			if alt != bag_loc:
				fixes["harvey_location"] = alt
				break

	var harvey_floor: String = _location_to_floor(harvey_loc)
	if principal_floor != "" and principal_floor == harvey_floor:
		errors.append("Principal zombie is on the same floor as Harvey (%s)" % principal_floor)
		for alt: String in valid_principal_floors:
			if alt != harvey_floor:
				fixes["principal_floor"] = alt
				break

	var npcs: Dictionary = scenario.get("npcs", {})
	var bag_knowers: int = 0
	var harvey_knowers: int = 0
	var principal_knowers: int = 0

	for npc_id: String in CLUE_NPC_IDS:
		if npc_id not in npcs:
			errors.append("Missing NPC data for: '%s'" % npc_id)
			continue
		var npc_data: Dictionary = npcs[npc_id]
		if npc_data.get("knows_backpack", false):
			bag_knowers += 1
		if npc_data.get("knows_harvey", false):
			harvey_knowers += 1
		if npc_data.get("knows_principal", false):
			principal_knowers += 1

	if bag_knowers < 2:
		errors.append("Only %d NPC(s) know about the backpack (need at least 2)" % bag_knowers)
	if harvey_knowers < 2:
		errors.append("Only %d NPC(s) know about Harvey (need at least 2)" % harvey_knowers)
	if principal_knowers < 2:
		errors.append("Only %d NPC(s) know about the principal (need at least 2)" % principal_knowers)

	if errors.is_empty():
		return {"valid": true}
	return {"valid": false, "errors": errors, "fixes": fixes}

func _location_to_floor(location: String) -> String:
	match location:
		"gym", "science_lab":
			return "ground"
		"classroom_a", "locker_room":
			return "floor1"
		"library", "computer_lab":
			return "top"
	return ""

# ── NPC prompt generation ─────────────────────────────────────────────────────

## Returns a personalised Ollama system prompt for the given NPC.
## Returns "" if no scenario has been generated yet or npc_id is unrecognised.
func get_npc_system_prompt(npc_id: String) -> String:
	if current_scenario.is_empty():
		return ""

	# Non-clue NPCs get a simpler prompt
	if npc_id not in CLUE_NPC_IDS:
		return _build_generic_prompt(npc_id)

	var npc_data: Dictionary = current_scenario.get("npcs", {}).get(npc_id, {})
	if npc_data.is_empty():
		return ""

	var knowledge_block: String = _build_knowledge_block(npc_id)
	var ignorance_block: String = _build_ignorance_block(npc_id)

	return NPC_SYSTEM_PROMPT_TEMPLATE.format({
		"npc_display_name": npc_display_names.get(npc_id, npc_id),
		"role_description": npc_roles.get(npc_id, "person"),
		"room_name": npc_rooms.get(npc_id, "a room"),
		"floor_name": npc_floors.get(npc_id, "a floor"),
		"scenario_narrative": str(current_scenario.get("scenario_narrative", "")),
		"emotional_state": str(npc_data.get("emotional_state", "scared")),
		"demeanor": str(npc_data.get("demeanor", "Trying to stay calm.")),
		"knowledge_block": knowledge_block,
		"ignorance_block": ignorance_block,
		"personality_type": npc_personalities.get(npc_id, "CAUTIOUS"),
	})

func _build_generic_prompt(npc_id: String) -> String:
	# For non-clue NPCs — they have no objective knowledge
	var room: String = npc_rooms.get(npc_id, "a room")
	var floor: String = npc_floors.get(npc_id, "a floor")
	var role: String = npc_roles.get(npc_id, "person")
	var display_name: String = npc_display_names.get(npc_id, npc_id)
	var narrative: String = str(current_scenario.get("scenario_narrative", ""))

	return NPC_GENERIC_SYSTEM_PROMPT_TEMPLATE.format({
		"npc_display_name": display_name,
		"role_description": role,
		"room_name": room,
		"floor_name": floor,
		"scenario_narrative": narrative,
	})

func _build_knowledge_block(npc_id: String) -> String:
	var npc_data: Dictionary = current_scenario["npcs"][npc_id]
	var lines: Array[String] = []
	if npc_data.get("knows_backpack", false):
		lines.append("- BACKPACK: " + str(npc_data.get("backpack_knowledge", "")))
	if npc_data.get("knows_harvey", false):
		lines.append("- HARVEY: " + str(npc_data.get("harvey_knowledge", "")))
	if npc_data.get("knows_principal", false):
		lines.append("- PRINCIPAL: " + str(npc_data.get("principal_knowledge", "")))
	if lines.is_empty():
		lines.append("- You were sheltering in place and didn't witness the key events. You don't know where things are.")
	return "\n".join(lines)

func _build_ignorance_block(npc_id: String) -> String:
	var npc_data: Dictionary = current_scenario["npcs"][npc_id]
	var lines: Array[String] = []
	if not npc_data.get("knows_backpack", false):
		lines.append("- You do NOT know where Archie's backpack is.")
	if not npc_data.get("knows_harvey", false):
		lines.append("- You do NOT know where Harvey is hiding.")
	if not npc_data.get("knows_principal", false):
		lines.append("- You do NOT know which floor the principal zombie is on.")
	return "\n".join(lines)

# ── Convenience accessors ─────────────────────────────────────────────────────

func get_bag_location() -> String:
	return str(current_scenario.get("backpack", {}).get("location", ""))

func get_harvey_location() -> String:
	return str(current_scenario.get("harvey", {}).get("location", ""))

func get_principal_floor() -> String:
	return str(current_scenario.get("principal_zombie", {}).get("floor", ""))

func has_scenario() -> bool:
	return not current_scenario.is_empty()
