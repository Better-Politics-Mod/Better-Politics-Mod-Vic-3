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
    "can_be_target", "amenability_threshold", "law_stance_change", "on_confirm", "effect", "sponsor_effect", "target_effect",
])
const REPEATABLE_KEYS = Set(["law_stance_change"])
const PASSING_EFFECTS = ["effect", "sponsor_effect", "target_effect"]

struct AmendmentList
    candidate::String
    item_to_type::Union{String, Nothing}
end

const AMENDMENT_LISTS = Dict(
    "possible_amendment_type" => AmendmentList("bpm_amendment_is_sway_candidate", nothing),
    "scope_amendment" => AmendmentList("bpm_amendment_is_sway_removal_candidate", "type"),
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

struct Sway
    key::String
    possible::Block
    weight::Node
    would_sponsor::Block
    can_be_target::Block
    amenability_threshold::Node
    selection::Union{AmendmentSelection, Nothing}
    needs_amendment::Bool
    stance_changes::Vector{StanceChange}
    on_confirm::Block
    passing_effects::Dict{String, Block}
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

function build_stance_change(node, place)
    place = "$place, law_stance_change"
    node isa Block || fail("$place: must be a block")
    inner = index_fields(node, Set(["trigger", "value"]), place)
    return StanceChange(block_field(inner, "trigger", place, always()), field(inner, "value", place))
end

function build_sway(item, file)
    item isa Field || fail("$file: unexpected value '$(item.text)'")
    place = "$file, $(item.key)"
    occursin(r"^[A-Za-z]\w*$", item.key) || fail("$place: not a valid sway name")
    item.value isa Block || fail("$place: a sway must be a block")
    fields = index_fields(item.value, SWAY_KEYS, place; repeatable = REPEATABLE_KEYS)

    selection = build_selection(fields, place)
    needs_amendment = bool_field(fields, "would_sponsor_amendment_check", place)
    needs_amendment && selection === nothing &&
        fail("$place: 'would_sponsor_amendment_check' needs an 'amendment_selection'")

    effects = Dict(key => block_field(fields, key, place) for key in PASSING_EFFECTS if haskey(fields, key))
    return Sway(
        item.key,
        block_field(fields, "possible", place, always()),
        field(fields, "weight", place, Scalar("1")),
        block_field(fields, "would_sponsor", place, always()),
        block_field(fields, "can_be_target", place, always()),
        field(fields, "amenability_threshold", place, Scalar("0")),
        selection,
        needs_amendment,
        [build_stance_change(node, place) for node in get(fields, "law_stance_change", Node[])],
        block_field(fields, "on_confirm", place, Block()),
        filter(effect -> !isempty(effect.second.items), effects),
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

is_sway(sway) = set("scope:sway", "flag:$(sway.key)")
in_hand(sway) = set("is_target_in_variable_list", hand_entry(sway))
hand_entry(sway) = block(set("name", "bpm_sway_hand"), set("target", "flag:$(sway.key)"))
save_as(name) = set("save_temporary_scope_as", name)

function is_any_sway(sways)
    isempty(sways) && return block(set("always", false))
    length(sways) == 1 && return block(is_sway(only(sways)))
    return block(set("OR", block((is_sway(s) for s in sways)...)))
end

function for_sway(sways, condition)
    isempty(sways) && return block(set("always", false))
    branches = map(enumerate(sways)) do (i, s)
        set(i == 1 ? "trigger_if" : "trigger_else_if", block(set("limit", block(is_sway(s))), condition(s)))
    end
    return block(branches..., set("trigger_else", block(set("always", false))))
end

if_sway(sway, items...) = set("if", block(set("limit", block(is_sway(sway))), items...))

sum_for_sway(sways, item) = block(set("value", 0), (if_sway(s, item(s)) for s in sways)...)

function toward_player_side(value)
    length(value.items) == 1 && return value
    return block(value.items..., set("multiply", "owner.bpm_sway_side_sign"))
end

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
    return block(set("value", 0), changes...)
end

struct Definition
    scopes::String
    key::String
    value::Node
end

function trigger_definitions(sways)
    selecting = filter(s -> s.selection !== nothing, sways)
    definitions = Definition[]
    for s in sways
        push!(definitions,
            Definition("this = country, scope:law", "$(s.key)_possible", s.possible),
            Definition("this = ig, scope:law", "$(s.key)_would_sponsor", s.would_sponsor),
            Definition("this = ig, scope:law, scope:sponsor, scope:amendment_candidate", "$(s.key)_can_be_target", s.can_be_target),
        )
    end
    push!(definitions,
        Definition("this = ig, scope:law, scope:sway", "bpm_sway_would_sponsor",
            for_sway(sways, s -> set("$(s.key)_would_sponsor", true))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:amendment_candidate", "bpm_sway_can_be_target",
            for_sway(sways, s -> set("$(s.key)_can_be_target", true))),
        Definition("scope:sway", "bpm_sway_needs_amendment",
            is_any_sway(filter(s -> s.needs_amendment, sways))),
        Definition("scope:law, scope:sway, scope:sponsor", "bpm_sway_has_amendment_candidate",
            for_sway(selecting, s -> set("scope:law", block(set("any_$(s.selection.from)", block(
                set(amendment_list(s).candidate, true),
                set(amendment_weight(s), 0; operator = ">"),
            )))))),
    )
    return definitions
end

function value_definitions(sways)
    selecting = filter(s -> s.selection !== nothing, sways)
    changing = filter(s -> !isempty(s.stance_changes), sways)
    definitions = [Definition("this = country, scope:law", "$(s.key)_weight", block(body(s.weight)...)) for s in sways]
    for s in sways
        push!(definitions, Definition("this = ig, scope:law, scope:sponsor, scope:amendment_candidate",
            "$(s.key)_amenability_threshold", block(body(s.amenability_threshold)...)))
    end
    for s in selecting
        push!(definitions, Definition("this = ig (sponsor), scope:law, scope:amendment_candidate",
            "$(s.key)_amendment_weight", block(body(s.selection.weight)...)))
    end
    for s in changing
        push!(definitions, Definition("this = ig, scope:law, scope:sponsor, scope:target",
            "$(s.key)_stance_change", stance_change_value(s)))
    end
    push!(definitions,
        Definition("this = ig (sponsor), scope:law, scope:sway, scope:amendment_candidate", "bpm_sway_amendment_weight",
            sum_for_sway(selecting, s -> set("add", "$(s.key)_amendment_weight"))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:amendment_candidate", "bpm_sway_amenability_threshold",
            sum_for_sway(sways, s -> set("add", "$(s.key)_amenability_threshold"))),
        Definition("this = ig, scope:law, scope:sway, scope:sponsor, scope:target", "bpm_sway_stance_change",
            toward_player_side(sum_for_sway(changing, s -> set("add", "$(s.key)_stance_change")))),
        Definition("this = law, scope:law, scope:sway, scope:sponsor", "bpm_sway_predict_amendment",
            sum_for_sway(selecting, predict_amendment)),
    )
    return definitions
end

function effect_definitions(sways)
    draw(s) = set("1", block(
        set("trigger", block(set("NOT", block(in_hand(s))), set("$(s.key)_possible", true))),
        set("modifier", block(set("value", "$(s.key)_weight"))),
        set("add_to_variable_list", hand_entry(s)),
    ))
    discard(s) = set("if", block(
        set("limit", block(in_hand(s), set("$(s.key)_possible", false))),
        set("remove_list_variable", hand_entry(s)),
    ))
    function passing(s)
        run = Any[]
        haskey(s.passing_effects, "effect") && push!(run, set("$(s.key)_effect", true))
        haskey(s.passing_effects, "sponsor_effect") &&
            push!(run, set("scope:sponsor", block(set("$(s.key)_sponsor_effect", true))))
        haskey(s.passing_effects, "target_effect") &&
            push!(run, set("scope:target", block(set("$(s.key)_target_effect", true))))
        return if_sway(s, run...)
    end

    definitions = Definition[]
    scopes = Dict("effect" => "this = country", "sponsor_effect" => "this = ig (sponsor)", "target_effect" => "this = ig (target)")
    for s in sways, key in PASSING_EFFECTS
        haskey(s.passing_effects, key) || continue
        push!(definitions, Definition("$(scopes[key]), scope:law, scope:sponsor, scope:target", "$(s.key)_$key", s.passing_effects[key]))
    end
    confirming = filter(s -> !isempty(s.on_confirm.items), sways)
    for s in confirming
        push!(definitions, Definition("this = country, scope:law, scope:sponsor, scope:target, scope:amendment_candidate",
            "$(s.key)_on_confirm", s.on_confirm))
    end
    selecting = filter(s -> s.selection !== nothing, sways)
    affecting = filter(s -> !isempty(s.passing_effects), sways)
    push!(definitions,
        Definition("this = country, scope:law", "bpm_draw_sway",
            isempty(sways) ? block() : block(set("random_list", block((draw(s) for s in sways)...)))),
        Definition("this = country, scope:law", "bpm_discard_impossible_sways", block((discard(s) for s in sways)...)),
        Definition("this = law, scope:law, scope:sway, scope:sponsor", "bpm_sway_predict_amendment_effect",
            block((if_sway(s, predict_amendment(s)) for s in selecting)...)),
        Definition("this = country, scope:law, scope:sway, scope:sponsor, scope:target", "bpm_sway_passing_effects",
            block((passing(s) for s in affecting)...)),
        Definition("this = country, scope:law, scope:sway, scope:sponsor, scope:target, scope:amendment_candidate", "bpm_sway_on_confirm",
            block((if_sway(s, set("$(s.key)_on_confirm", true)) for s in confirming)...)),
    )
    return definitions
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
    for s in sways, key in ("$(s.key)_name", "$(s.key)_desc")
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
