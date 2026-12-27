#!/usr/bin/env julia
#
# Turns the sway definitions in sways/*.txt into the script files used by the sway framework.
#
#   julia support-scripts/sways/generate_sways.jl [sways folder] [mod folder]
#
# The format of a definition is documented in sways/sways.md.

module SwayGenerator

const REPO = normpath(joinpath(@__DIR__, "..", ".."))
const BOM = '\ufeff'

const SWAY_KEYS = Set([
    "possible", "weight", "amendment_selection", "would_sponsor", "would_sponsor_amendment_check",
    "can_be_target", "amenability_threshold", "law_stance_changes", "on_confirm", "effect", "sponsor_effect", "target_effect",
    "automatic", "side", "automatic_sponsor_weight", "target_selection", "automatic_target_weight",
])
const AUTOMATIC_KEYS = ["side", "automatic_sponsor_weight"]
const ALL_TARGETS = "automatically_select_all"
const ONE_TARGET = "automatically_select_one"
const PLAYER_ONE_TARGET = "player_selects_one"
const PLAYER_ANY_TARGETS = "player_selects_any"
const TARGET_SELECTIONS = [ALL_TARGETS, ONE_TARGET, PLAYER_ONE_TARGET, PLAYER_ANY_TARGETS]
const PLAYER_TARGET_SELECTIONS = [PLAYER_ONE_TARGET, PLAYER_ANY_TARGETS]
const TARGET_LIST = "target_list"
const SIDES = ["support", "oppose", "player", "opponent"]
const NO_AUTOMATIC_SWAY_WEIGHT = 100
const PLAYED_SWAY_SCOPE = "scope:ongoing_sway"
const PASSING_EFFECTS = ["effect", "sponsor_effect", "target_effect"]

struct AmendmentList
    candidate::String
    item_to_type::Union{String, Nothing}
    item_link::String
end

const AMENDMENT_LISTS = Dict(
    "possible_amendment_type" => AmendmentList("bpm_amendment_is_sway_candidate", nothing, "this"),
    "scope_amendment" => AmendmentList("bpm_amendment_is_sway_removal_candidate", "type", "type"),
)

struct SwayError <: Exception
    message::String
end
Base.showerror(io::IO, e::SwayError) = print(io, e.message)

fail(message) = throw(SwayError(message))

# ================================ Parsing ================================

struct Token
    text::String
    line::Int
end

abstract type Node end

struct Scalar <: Node
    text::String
end

struct Block <: Node
    items::Vector{Any}
end

struct Field
    key::String
    operator::String
    value::Node
    line::Int
end

Block() = Block(Any[])

const TOKEN = r"\"(?:\\.|[^\"\\])*\"|[{}]|\?=|[<>!=]=|[<>=]|[^\s{}\"=<>!?#]+"
const OPERATORS = Set(["=", "?=", "==", "!=", "<", ">", "<=", ">="])

function strip_comment(line)
    quoted = false
    for (i, c) in pairs(line)
        c == '"' && (quoted = !quoted)
        c == '#' && !quoted && return line[1:prevind(line, i)]
    end
    return line
end

function tokenize(text, file)
    tokens = Token[]
    for (number, line) in enumerate(split(lstrip(text, BOM), '\n'))
        code = strip_comment(line)
        rest = replace(code, TOKEN => "")
        isempty(strip(rest)) || fail("$file:$number: cannot read '$(strip(rest))'")
        append!(tokens, Token(m.match, number) for m in eachmatch(TOKEN, code))
    end
    return tokens
end

function parse_items(tokens, position, file; nested)
    items = Any[]
    while position <= length(tokens)
        token = tokens[position]
        if token.text == "}"
            nested || fail("$file:$(token.line): unexpected '}'")
            return items, position + 1
        elseif token.text == "{" || token.text in OPERATORS
            fail("$file:$(token.line): unexpected '$(token.text)'")
        elseif position < length(tokens) && tokens[position + 1].text in OPERATORS
            operator = tokens[position + 1].text
            value, position = parse_value(tokens, position + 2, file, token.line)
            push!(items, Field(token.text, operator, value, token.line))
        else
            push!(items, Scalar(token.text))
            position += 1
        end
    end
    nested && fail("$file: missing '}' at the end of the file")
    return items, position
end

function parse_value(tokens, position, file, line)
    position <= length(tokens) || fail("$file:$line: missing value")
    token = tokens[position]
    if token.text == "{"
        items, position = parse_items(tokens, position + 1, file; nested = true)
        return Block(items), position
    elseif token.text == "}" || token.text in OPERATORS
        fail("$file:$(token.line): unexpected '$(token.text)'")
    end
    return Scalar(token.text), position + 1
end

parse_script(text, file) = first(parse_items(tokenize(text, file), 1, file; nested = false))

# ================================ Sways ================================

struct AmendmentSelection
    from::String
    weight::Node
end

struct StanceChange
    trigger::Block
    value::Node
end

struct Automatic
    side::String
    sponsor_weight::Node
end

struct TargetSelection
    mode::String
    weight::Node
end

struct Sway
    key::String
    possible::Block
    weight::Node
    would_sponsor::Block
    can_be_target::Block
    targets::TargetSelection
    amenability_threshold::Union{Node, Nothing}
    selection::Union{AmendmentSelection, Nothing}
    needs_amendment::Bool
    stance_changes::Vector{StanceChange}
    on_confirm::Block
    passing_effects::Dict{String, Block}
    automatic::Union{Automatic, Nothing}
end

always() = Block(Any[Field("always", "=", Scalar("yes"), 0)])

function index_fields(block, allowed, place; repeatable = Set{String}())
    fields = Dict{String, Vector{Node}}()
    for item in block.items
        item isa Field || fail("$place: unexpected value '$(item.text)'")
        item.operator == "=" || fail("$place: '$(item.key)' must use '='")
        item.key in allowed || fail("$place: unknown key '$(item.key)' on line $(item.line)")
        values = get!(fields, item.key, Node[])
        isempty(values) || item.key in repeatable || fail("$place: '$(item.key)' is defined twice")
        push!(values, item.value)
    end
    return fields
end

function field(fields, key, place, default = nothing)
    haskey(fields, key) && return only(fields[key])
    default === nothing && fail("$place: '$key' is missing")
    return default
end

function block_field(fields, key, place, default = nothing)
    value = field(fields, key, place, default)
    value isa Block || fail("$place: '$key' must be a block")
    return value
end

function bool_field(fields, key, place)
    value = field(fields, key, place, Scalar("no"))
    value isa Scalar && value.text in ("yes", "no") || fail("$place: '$key' must be yes or no")
    return value.text == "yes"
end

function build_selection(fields, place)
    haskey(fields, "amendment_selection") || return nothing
    place = "$place, amendment_selection"
    inner = index_fields(block_field(fields, "amendment_selection", place), Set(["from", "weight"]), place)
    from = field(inner, "from", place)
    from isa Scalar && haskey(AMENDMENT_LISTS, from.text) ||
        fail("$place: 'from' must be one of $(join(sort!(collect(keys(AMENDMENT_LISTS))), ", "))")
    return AmendmentSelection(from.text, field(inner, "weight", place))
end

is_target_check(item::Field) =
    item.key == "is_in_list" && item.operator == "=" && item.value isa Scalar && item.value.text == TARGET_LIST

function check_ongoing(value::Scalar, place)
    occursin(r"\bscope:target\b", value.text) &&
        fail("$place: a sway can have several targets, use 'is_in_list = $TARGET_LIST' instead of 'scope:target'")
    value.text == TARGET_LIST && fail("$place: '$TARGET_LIST' can only be used as 'is_in_list = $TARGET_LIST'")
    for m in eachmatch(r"\bscope:(law|amendment_candidate|predicted_amendment)\b", value.text)
        fail("$place: '$(m.match)' is not available, the change applies for as long as the sway is played")
    end
end
check_ongoing(value::Block, place) = foreach(item -> check_ongoing(item, place), value.items)
function check_ongoing(item::Field, place)
    is_target_check(item) && return
    check_ongoing(Scalar(item.key), place)
    check_ongoing(item.value, place)
end

function build_stance_changes(fields, place)
    haskey(fields, "law_stance_changes") || return StanceChange[]
    place = "$place, law_stance_changes"
    changes = block_field(fields, "law_stance_changes", place)
    check_ongoing(changes, place)
    inner = index_fields(changes, Set(["change"]), place; repeatable = Set(["change"]))
    return [build_stance_change(node, place) for node in get(inner, "change", Node[])]
end

function build_stance_change(node, place)
    node isa Block || fail("$place: 'change' must be a block")
    inner = index_fields(node, Set(["trigger", "value"]), place)
    return StanceChange(block_field(inner, "trigger", place, always()), field(inner, "value", place))
end

function build_automatic(fields, place)
    if !bool_field(fields, "automatic", place)
        for key in AUTOMATIC_KEYS
            haskey(fields, key) && fail("$place: '$key' needs 'automatic = yes'")
        end
        return nothing
    end
    haskey(fields, "weight") || fail("$place: an automatic sway needs a 'weight', compared each month to the other automatic sways and to $NO_AUTOMATIC_SWAY_WEIGHT for nothing happening")
    haskey(fields, "amendment_selection") && !bool_field(fields, "would_sponsor_amendment_check", place) &&
        fail("$place: an automatic sway with an 'amendment_selection' needs 'would_sponsor_amendment_check = yes'")
    side = field(fields, "side", place, Scalar("player"))
    side isa Scalar && side.text in SIDES || fail("$place: 'side' must be one of $(join(SIDES, ", "))")
    return Automatic(
        side.text,
        field(fields, "automatic_sponsor_weight", place, Scalar("1")),
    )
end

function build_targets(fields, automatic, place)
    mode = field(fields, "target_selection", place, Scalar(automatic ? ONE_TARGET : PLAYER_ONE_TARGET))
    mode isa Scalar && mode.text in TARGET_SELECTIONS ||
        fail("$place: 'target_selection' must be one of $(join(TARGET_SELECTIONS, ", "))")
    automatic && mode.text in PLAYER_TARGET_SELECTIONS &&
        fail("$place: an automatic sway cannot use 'target_selection = $(mode.text)'")
    haskey(fields, "automatic_target_weight") && mode.text != ONE_TARGET &&
        fail("$place: 'automatic_target_weight' needs 'target_selection = $ONE_TARGET'")
    return TargetSelection(mode.text, field(fields, "automatic_target_weight", place, Scalar("1")))
end

function build_sway(item, file)
    item isa Field || fail("$file: unexpected value '$(item.text)'")
    place = "$file, $(item.key)"
    occursin(r"^[A-Za-z]\w*$", item.key) || fail("$place: not a valid sway name")
    item.value isa Block || fail("$place: a sway must be a block")
    fields = index_fields(item.value, SWAY_KEYS, place)

    selection = build_selection(fields, place)
    needs_amendment = bool_field(fields, "would_sponsor_amendment_check", place)
    needs_amendment && selection === nothing &&
        fail("$place: 'would_sponsor_amendment_check' needs an 'amendment_selection'")

    automatic = build_automatic(fields, place)
    effects = Dict(key => block_field(fields, key, place) for key in PASSING_EFFECTS if haskey(fields, key))
    return Sway(
        item.key,
        block_field(fields, "possible", place, always()),
        field(fields, "weight", place, Scalar("1")),
        block_field(fields, "would_sponsor", place, always()),
        block_field(fields, "can_be_target", place, always()),
        build_targets(fields, automatic !== nothing, place),
        haskey(fields, "amenability_threshold") ? field(fields, "amenability_threshold", place) : nothing,
        selection,
        needs_amendment,
        build_stance_changes(fields, place),
        block_field(fields, "on_confirm", place, Block()),
        filter(effect -> !isempty(effect.second.items), effects),
        automatic,
    )
end

function load_sways(folder)
    isdir(folder) || fail("$folder is not a folder")
    sways = Sway[]
    origin = Dict{String, String}()
    for (root, _, names) in walkdir(folder), name in sort(names)
        endswith(name, ".txt") || continue
        file = relpath(joinpath(root, name), folder)
        for item in parse_script(read(joinpath(root, name), String), file)
            sway = build_sway(item, file)
            haskey(origin, sway.key) && fail("$file: '$(sway.key)' is already defined in $(origin[sway.key])")
            origin[sway.key] = file
            push!(sways, sway)
        end
    end
    return sort!(sways; by = sway -> sway.key)
end

# ================================ Building script ================================

node(value::Node) = value
node(value::Bool) = Scalar(value ? "yes" : "no")
node(value) = Scalar(string(value))

set(key, value; operator = "=") = Field(key, operator, node(value), 0)
block(items...) = Block(Any[items...])
body(value::Block) = value.items
body(value::Scalar) = Any[set("value", value)]

is_automatic(sway) = sway.automatic !== nothing
selects(modes...) = sway -> sway.targets.mode in modes
is_sway(s; sway = "scope:sway") = set(sway, "flag:$(s.key)")
in_hand(sway) = set("is_target_in_variable_list", hand_entry(sway))
hand_entry(sway) = block(set("name", "bpm_sway_hand"), set("target", "flag:$(sway.key)"))
save_as(name) = set("save_temporary_scope_as", name)

function is_any_sway(sways)
    isempty(sways) && return block(set("always", false))
    length(sways) == 1 && return block(is_sway(only(sways)))
    return block(set("OR", block((is_sway(s) for s in sways)...)))
end

function for_sway(sways, items; otherwise = set("always", false))
    isempty(sways) && return block(otherwise)
    branches = map(enumerate(sways)) do (i, s)
        set(i == 1 ? "trigger_if" : "trigger_else_if", block(set("limit", block(is_sway(s))), items(s)...))
    end
    return block(branches..., set("trigger_else", block(otherwise)))
end

if_sway(s, items...; sway = "scope:sway") = set("if", block(set("limit", block(is_sway(s; sway))), items...))

sum_for_sway(sways, item; sway = "scope:sway") = block(set("value", 0), (if_sway(s, item(s); sway) for s in sways)...)

amendment_list(sway) = AMENDMENT_LISTS[sway.selection.from]

function amendment_weight(sway)
    link = amendment_list(sway).item_to_type
    return link === nothing ? "bpm_amendment_sway_weight" : "$link.bpm_amendment_sway_weight"
end

function save_amendment(sway)
    link = amendment_list(sway).item_to_type
    saved = save_as("predicted_amendment")
    return link === nothing ? saved : set("this.$link", block(saved))
end

predict_amendment(sway) = set("ordered_$(sway.selection.from)", block(
    set("limit", block(set(amendment_list(sway).candidate, true))),
    set("order_by", amendment_weight(sway)),
    set("position", 0),
    set("check_range_bounds", false),
    set("if", block(
        set("limit", block(set(amendment_weight(sway), 0; operator = ">"))),
        save_amendment(sway),
    )),
))

function stance_change_value(sway)
    changes = (
        set("if", block(set("limit", change.trigger), set("add", change.value)))
        for change in sway.stance_changes
    )
    side = is_automatic(sway) ? sway.automatic.side : "player"
    signs = Field[]
    side in ("oppose", "opponent") && push!(signs, set("multiply", -1))
    side in ("player", "opponent") && push!(signs, set("multiply", "owner.bpm_player_side_sign"))
    return block(set("value", 0), changes..., signs...)
end

replace_target_checks(value::Scalar, check) = value
replace_target_checks(value::Block, check) = Block(Any[replace_target_checks(item, check) for item in value.items])
replace_target_checks(item::Field, check) = is_target_check(item) ? check :
    Field(item.key, item.operator, replace_target_checks(item.value, check), item.line)

const IS_CHECKED_TARGET = set("this", "scope:checked_target")
const IS_PREDICTED_TARGET = set("bpm_ig_is_target_of_sway", true)
const IS_PLAYED_TARGET = set(PLAYED_SWAY_SCOPE, block(
    set("is_target_in_variable_list", block(set("name", "bpm_sway_targets"), set("target", "prev"))),
))

in_played_sway(text::String) = replace(text, r"\bscope:sponsor\b" => "$PLAYED_SWAY_SCOPE.var:bpm_sway_sponsor")
in_played_sway(value::Scalar) = Scalar(in_played_sway(value.text))
in_played_sway(value::Block) = Block(Any[in_played_sway(item) for item in value.items])
in_played_sway(item::Field) = Field(in_played_sway(item.key), item.operator, in_played_sway(item.value), item.line)

struct Definition
    scopes::String
    key::String
    value::Node
end

against_law(sway) = sway.automatic.side in ("support", "oppose") ? set("always", sway.automatic.side == "oppose") :
    set("bpm_player_opposes_enactment", sway.automatic.side == "player")

function trigger_definitions(sways)
    selecting = filter(s -> s.selection !== nothing, sways)
    sided = filter(s -> is_automatic(s) && s.automatic.side != "player", sways)
    definitions = [Definition("this = country, scope:law", "$(s.key)_possible", s.possible) for s in sways]
    push!(definitions,
        Definition("this = ig, scope:law, scope:sway", "bpm_sway_would_sponsor",
            for_sway(sways, s -> s.would_sponsor.items)),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:amendment_candidate, scope:predicted_amendment, scope:checked_target", "bpm_sway_can_be_target",
            for_sway(sways, s -> s.can_be_target.items)),
        Definition("scope:sway", "bpm_sway_selects_all_targets",
            is_any_sway(filter(selects(ALL_TARGETS), sways))),
        Definition("scope:sway", "bpm_sway_selects_one_target",
            is_any_sway(filter(selects(ONE_TARGET), sways))),
        Definition("scope:sway", "bpm_sway_player_selects_targets",
            is_any_sway(filter(selects(PLAYER_TARGET_SELECTIONS...), sways))),
        Definition("scope:sway", "bpm_sway_player_selects_several_targets",
            is_any_sway(filter(selects(PLAYER_ANY_TARGETS), sways))),
        Definition("this = country, scope:sway", "bpm_sway_is_against_law",
            for_sway(sided, s -> [against_law(s)]; otherwise = set("bpm_player_opposes_enactment", true))),
        Definition("scope:sway", "bpm_sway_needs_amendment",
            is_any_sway(filter(s -> s.needs_amendment, sways))),
        Definition("scope:law, scope:sway, scope:sponsor", "bpm_sway_has_amendment_candidate",
            for_sway(selecting, s -> [set("scope:law", block(set("any_$(s.selection.from)", block(
                set(amendment_list(s).candidate, true),
                set(amendment_weight(s), 0; operator = ">"),
            ))))])),
        Definition("scope:law, scope:sway, scope:sponsor, scope:predicted_amendment", "bpm_sway_predicted_amendment_is_possible",
            for_sway(selecting, s -> [set("scope:law", block(set("any_$(s.selection.from)", block(
                set("scope:predicted_amendment", amendment_list(s).item_link),
                set(amendment_list(s).candidate, true),
                set(amendment_weight(s), 0; operator = ">"),
            ))))])),
    )
    return definitions
end

function value_definitions(sways)
    selecting = filter(s -> s.selection !== nothing, sways)
    changing = filter(s -> !isempty(s.stance_changes), sways)
    demanding = filter(s -> s.amenability_threshold !== nothing, sways)
    automatic = filter(is_automatic, sways)
    return [
        Definition("this = ig (sponsor), scope:law, scope:sway, scope:amendment_candidate", "bpm_sway_amendment_weight",
            sum_for_sway(selecting, s -> set("add", s.selection.weight))),
        Definition("this = ig (sponsor), scope:law, scope:sway", "bpm_sway_automatic_sponsor_weight",
            sum_for_sway(automatic, s -> set("add", s.automatic.sponsor_weight))),
        Definition("this = ig (target), scope:law, scope:sway, scope:sponsor, scope:amendment_candidate", "bpm_sway_automatic_target_weight",
            sum_for_sway(filter(selects(ONE_TARGET), sways), s -> set("add", s.targets.weight))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:amendment_candidate", "bpm_sway_amenability_threshold",
            sum_for_sway(demanding, s -> set("add", s.amenability_threshold))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:checked_target", "bpm_sway_stance_change_as_target",
            sum_for_sway(changing, s -> set("add", replace_target_checks(stance_change_value(s), IS_CHECKED_TARGET)))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:best_target", "bpm_sway_stance_change",
            sum_for_sway(changing, s -> set("add", replace_target_checks(stance_change_value(s), IS_PREDICTED_TARGET)))),
        Definition("this = ig, $PLAYED_SWAY_SCOPE", "bpm_ongoing_sway_stance_change",
            sum_for_sway(changing, s -> set("add", replace_target_checks(in_played_sway(stance_change_value(s)), IS_PLAYED_TARGET)); sway = "$PLAYED_SWAY_SCOPE.var:bpm_sway_type")),
        Definition("this = container", "bpm_played_sway_has_stance_changes",
            sum_for_sway(changing, s -> set("add", 1); sway = "var:bpm_sway_type")),
        Definition("this = law, scope:law, scope:sway, scope:sponsor", "bpm_sway_predict_amendment",
            sum_for_sway(selecting, predict_amendment)),
    ]
end

function effect_definitions(sways)
    draw(s) = set("1", block(
        set("trigger", block(set("NOT", block(in_hand(s))), set("$(s.key)_possible", true))),
        set("modifier", block(body(s.weight)...)),
        set("add_to_variable_list", hand_entry(s)),
    ))
    discard(s) = set("if", block(
        set("limit", block(in_hand(s), set("$(s.key)_possible", false))),
        set("remove_list_variable", hand_entry(s)),
    ))
    in_running(s) = block(set("name", "bpm_playable_automatic_sways"), set("target", "flag:$(s.key)"))
    check(s) = set("if", block(
        set("limit", block(
            (s.automatic.side in ("player", "opponent") ? [set("has_variable", "bpm_sway_side")] : [])...,
            set("NOT", block(set("bpm_sway_was_played", block(set("sway", s.key))))),
            set("$(s.key)_possible", true),
        )),
        set("bpm_check_automatic_sway", block(set("sway", s.key))),
    ))
    roll(s) = set("0", block(
        set("trigger", block(set("is_target_in_local_variable_list", in_running(s)))),
        set("modifier", block(set("add", s.weight))),
        set("bpm_play_automatic_sway", block(set("sway", s.key))),
    ))
    function passing(s)
        run = Any[]
        haskey(s.passing_effects, "effect") && append!(run, s.passing_effects["effect"].items)
        haskey(s.passing_effects, "sponsor_effect") && push!(run, set("scope:sponsor", s.passing_effects["sponsor_effect"]))
        haskey(s.passing_effects, "target_effect") && push!(run, set("every_in_list", block(
            set("list", TARGET_LIST),
            s.passing_effects["target_effect"].items...,
        )))
        return if_sway(s, run...)
    end

    confirming = filter(s -> !isempty(s.on_confirm.items), sways)
    selecting = filter(s -> s.selection !== nothing, sways)
    affecting = filter(s -> !isempty(s.passing_effects), sways)
    automatic = filter(is_automatic, sways)
    manual = filter(!is_automatic, sways)
    return [
        Definition("this = country, scope:law", "bpm_draw_sway",
            isempty(manual) ? block() : block(set("random_list", block((draw(s) for s in manual)...)))),
        Definition("this = country, scope:law", "bpm_discard_impossible_sways", block((discard(s) for s in manual)...)),
        Definition("this = country, scope:law", "bpm_check_automatic_sways", block((check(s) for s in automatic)...)),
        Definition("this = country, scope:law", "bpm_roll_automatic_sways",
            isempty(automatic) ? block() :
            block(set("random_list", block(set("$NO_AUTOMATIC_SWAY_WEIGHT", block()), (roll(s) for s in automatic)...)))),
        Definition("this = law, scope:law, scope:sway, scope:sponsor", "bpm_sway_predict_amendment_effect",
            block((if_sway(s, predict_amendment(s)) for s in selecting)...)),
        Definition("this = country, scope:law, scope:sway, scope:sponsor, target_list = list of igs", "bpm_sway_passing_effects",
            block((passing(s) for s in affecting)...)),
        Definition("this = country, scope:law, scope:sway, scope:sponsor, scope:amendment_candidate, scope:predicted_amendment, target_list = list of igs", "bpm_sway_on_confirm",
            block((if_sway(s, s.on_confirm.items...) for s in confirming)...)),
    ]
end

# ================================ Writing ================================

write_node(io, value::Scalar, depth) = print(io, value.text)

function write_node(io, value::Block, depth)
    if isempty(value.items)
        print(io, "{}")
    elseif all(item -> item isa Scalar, value.items)
        print(io, "{ ", join((item.text for item in value.items), " "), " }")
    else
        println(io, "{")
        for item in value.items
            print(io, "\t"^(depth + 1))
            write_item(io, item, depth + 1)
            println(io)
        end
        print(io, "\t"^depth, "}")
    end
end

write_item(io, item::Node, depth) = write_node(io, item, depth)
function write_item(io, item::Field, depth)
    print(io, item.key, " ", item.operator, " ")
    write_node(io, item.value, depth)
end

function render(definitions)
    chunks = map(definitions) do definition
        sprint() do io
            println(io, "# ", definition.scopes)
            write_item(io, Field(definition.key, "=", definition.value, 0), 0)
        end
    end
    return BOM * join(chunks, "\n\n") * "\n"
end

function localized_keys(mod)
    keys = Set{String}()
    for (root, _, names) in walkdir(joinpath(mod, "localization", "english")), name in names
        endswith(name, ".yml") || continue
        for line in eachline(joinpath(root, name))
            m = match(r"^\s*([\w.\-]+):\d*\s*\"", line)
            m === nothing || push!(keys, m[1])
        end
    end
    return keys
end

function generate(folder, mod)
    isdir(joinpath(mod, "common")) || fail("$mod is not a mod folder")
    sways = load_sways(folder)
    known = localized_keys(mod)
    for s in sways
        s.key in known && fail("$(s.key) must not be a localization key itself, use $(s.key)_name")
    end
    outputs = [
        ("scripted_triggers", "bpm_sways_generated_triggers.txt", trigger_definitions(sways)),
        ("script_values", "bpm_sways_generated_values.txt", value_definitions(sways)),
        ("scripted_effects", "bpm_sways_generated_effects.txt", effect_definitions(sways)),
    ]
    for (kind, name, definitions) in outputs
        path = joinpath(mod, "common", kind, name)
        write(path, render(definitions))
        println("wrote ", relpath(path))
    end
    println(length(sways), " sway(s): ", join((s.key for s in sways), ", "))
    for s in sways, key in (is_automatic(s) ? ("$(s.key)_name",) : ("$(s.key)_name", "$(s.key)_desc"))
        key in known || println(stderr, "warning: no English localization for ", key)
    end
end

function main(args)
    length(args) <= 2 || fail("usage: generate_sways.jl [sways folder] [mod folder]")
    folder = length(args) >= 1 ? args[1] : joinpath(REPO, "sways")
    mod = length(args) >= 2 ? args[2] : joinpath(REPO, "better-politics-mod")
    generate(folder, mod)
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    try
        SwayGenerator.main(ARGS)
    catch e
        e isa SwayGenerator.SwayError || rethrow()
        println(stderr, "error: ", e.message)
        exit(1)
    end
end
