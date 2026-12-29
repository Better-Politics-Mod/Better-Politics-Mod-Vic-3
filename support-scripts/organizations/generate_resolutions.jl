#!/usr/bin/env julia
#
# Turns the resolutions in organizations/resolutions/*.txt and the platforms in organizations/platforms/*.txt
# into the script files used by the organization framework.
#
#   julia support-scripts/organizations/generate_resolutions.jl [organizations folder] [mod folder]
#
# The format of a definition is documented in organizations/organizations.md.

module ResolutionGenerator

include(joinpath(@__DIR__, "..", "script_generation.jl"))
using .ScriptGeneration

const REPO = normpath(joinpath(@__DIR__, "..", ".."))

const RESOLUTION_KEYS = Set(["core", "contested", "lobby_is_present", "category", "icon", "possible", "monthly_effect", "on_pass", "on_repeal"])
const CORE_KEYS = ["contested", "lobby_is_present"]
const CONTESTED_KEYS = ["category", "possible", "on_pass", "on_repeal"]
# How much a platform wants a resolution. A resolution that isn't listed is neutral, which is worth 0.
const STANCE_LEVELS = ["preferred" => 2, "liked" => 1, "disliked" => -1, "hated" => -2]
const PLATFORM_KEYS = Set(["icon", "would_adopt", first.(STANCE_LEVELS)...])

const ICON_BACKGROUND = "\"gfx/interface/illustrations/institutions/culture.dds\""
const GENERATED_LOCALIZATION = "BPM_resolutions_generated_l_english.yml"

# ================================ Definitions ================================

struct Resolution
    key::String
    core::Bool
    contested::Vector{String}
    lobby_is_present::Union{Block, Nothing}
    category::Union{String, Nothing}
    icon::String
    possible::Block
    monthly_effect::Block
    on_pass::Block
    on_repeal::Block
end

struct Platform
    key::String
    icon::String
    would_adopt::Block
    stances::Dict{String, Vector{String}}
end

function text_field(fields, key, place)
    value = field(fields, key, place)
    value isa Scalar || fail("$place: '$key' must be a single value")
    return value.text
end

function image_field(fields, key, place)
    image = text_field(fields, key, place)
    occursin(r"^\".+\.dds\"$", image) || fail("$place: '$key' must be a quoted path to a .dds file")
    return image
end

function name_field(fields, key, place)
    name = text_field(fields, key, place)
    occursin(r"^[A-Za-z]\w*$", name) || fail("$place: '$key' is not a valid name")
    return name
end

# A resolution without a category gets one of its own, so the rest of the generator only has to know about categories.
single_category(resolution) = "$(resolution)_category"

function names_field(fields, key, place)
    value = block_field(fields, key, place, Block())
    all(item -> item isa Scalar, value.items) || fail("$place: '$key' must be a list of names")
    names = String[item.text for item in value.items]
    allunique(names) || fail("$place: '$key' lists something twice")
    return names
end

function build_resolution(key, value, place)
    fields = index_fields(value, RESOLUTION_KEYS, place)
    core = bool_field(fields, "core", place)
    for contested_key in CONTESTED_KEYS
        core && haskey(fields, contested_key) &&
            fail("$place: '$contested_key' is not possible with 'core = yes', a core resolution never changes")
    end
    for core_key in CORE_KEYS
        !core && haskey(fields, core_key) && fail("$place: '$core_key' needs 'core = yes'")
    end
    return Resolution(
        key,
        core,
        names_field(fields, "contested", place),
        haskey(fields, "lobby_is_present") ? block_field(fields, "lobby_is_present", place) : nothing,
        core ? nothing : haskey(fields, "category") ? name_field(fields, "category", place) : single_category(key),
        image_field(fields, "icon", place),
        block_field(fields, "possible", place, always()),
        block_field(fields, "monthly_effect", place, Block()),
        block_field(fields, "on_pass", place, Block()),
        block_field(fields, "on_repeal", place, Block()),
    )
end

function build_platform(key, value, place)
    fields = index_fields(value, PLATFORM_KEYS, place)
    stances = Dict(level => names_field(fields, level, place) for (level, _) in STANCE_LEVELS)
    listed = reduce(vcat, values(stances))
    isempty(listed) && fail("$place: needs at least one of $(join(("'$level'" for (level, _) in STANCE_LEVELS), ", "))")
    for name in listed
        count(==(name), listed) == 1 || fail("$place: '$name' is in more than one list")
    end
    return Platform(key, image_field(fields, "icon", place), block_field(fields, "would_adopt", place), stances)
end

function load_definitions(build, folder)
    isdir(folder) || fail("$folder is not a folder")
    definitions = []
    origin = Dict{String, String}()
    for (root, _, names) in walkdir(folder), name in sort(names)
        endswith(name, ".txt") || continue
        file = relpath(joinpath(root, name), folder)
        for item in parse_script(read(joinpath(root, name), String), file)
            item isa Field || fail("$file: unexpected value '$(item.text)'")
            place = "$file, $(item.key)"
            occursin(r"^[A-Za-z]\w*$", item.key) || fail("$place: not a valid name")
            item.value isa Block || fail("$place: must be a block")
            haskey(origin, item.key) && fail("$place: already defined in $(origin[item.key])")
            origin[item.key] = file
            push!(definitions, build(item.key, item.value, place))
        end
    end
    return sort!([definitions...]; by = definition -> definition.key)
end

contested_of(resolutions) = filter(r -> !r.core, resolutions)
categories_of(resolutions) = sort!(unique(r.category for r in contested_of(resolutions)))
members_of(category, resolutions) = [r for r in resolutions if r.category == category]

# A core resolution lists the categories it opens. A resolution without a category is listed by its own name.
function opened_categories(core_resolution, resolutions)
    return map(core_resolution.contested) do name
        name in categories_of(resolutions) && return name
        index = findfirst(r -> r.key == name, resolutions)
        index === nothing && fail("$(core_resolution.key): there is no category or resolution '$name'")
        listed = resolutions[index]
        listed.core && fail("$(core_resolution.key): '$name' is a core resolution, it can't be contested")
        listed.category == single_category(name) || fail("$(core_resolution.key): '$name' belongs to $(listed.category), list that instead")
        return listed.category
    end
end

core_of(resolutions) = filter(r -> r.core, resolutions)
openers_of(resolution, resolutions) = [c for c in core_of(resolutions) if resolution.category in opened_categories(c, resolutions)]

function check_references(resolutions, platforms)
    core = Dict(r.key => r.core for r in resolutions)
    for category in categories_of(resolutions)
        (haskey(core, category) || any(p -> p.key == category, platforms)) &&
            fail("$category is the name of a category and of a resolution or platform")
    end
    for c in core_of(resolutions)
        allunique(opened_categories(c, resolutions)) || fail("$(c.key): 'contested' lists a category twice")
    end
    for p in platforms
        haskey(core, p.key) && fail("$(p.key) is both a resolution and a platform")
        for name in reduce(vcat, values(p.stances))
            haskey(core, name) || fail("$(p.key): there is no resolution '$name'")
            core[name] && fail("$(p.key): '$name' is a core resolution, platforms only have opinions on contested resolutions")
        end
    end
end

# ================================ Building script ================================

flag(definition) = "flag:$(definition.key)"
is_flag(scope, keys) = length(keys) == 1 ? set(scope, "flag:$(only(keys))") :
    set("OR", block((set(scope, "flag:$key") for key in keys)...))
is_resolution(keys; scope = "scope:resolution") = is_flag(scope, keys)
keys_of(definitions) = [d.key for d in definitions]
has_core(r) = set("bpm_organization_has_core_resolution", block(set("resolution", r.key)))
passed(r) = set("is_target_in_variable_list", block(set("name", "bpm_passed_resolutions"), set("target", flag(r))))
when(limit, items...) = set("if", block(set("limit", block(limit...)), items...))

function any_of(conditions)
    isempty(conditions) && return block(set("always", false))
    length(conditions) == 1 && return block(only(conditions)...)
    return block(set("OR", block((length(c) == 1 ? only(c) : set("AND", block(c...)) for c in conditions)...)))
end

function trigger_definitions(resolutions, platforms)
    contested = contested_of(resolutions)
    admitting = filter(r -> r.lobby_is_present !== nothing, resolutions)
    return [
        (Definition("this = organization, scope:organization", "$(r.key)_possible", r.possible) for r in contested)...,
        (Definition("this = lobby, scope:organization", "$(r.key)_lobby_is_present", r.lobby_is_present) for r in admitting)...,
        Definition("this = lobby, scope:organization", "bpm_lobby_is_in_organization",
            any_of([[set("scope:organization", block(has_core(r))), set("$(r.key)_lobby_is_present", true)] for r in admitting])),
        (Definition("this = lobby", "$(p.key)_is_adopted", p.would_adopt) for p in platforms)...,
        Definition("this = lobby, scope:platform", "bpm_lobby_has_platform",
            any_of([[set("scope:platform", flag(p)), set("$(p.key)_is_adopted", true)] for p in platforms])),
    ]
end

function value_definitions(platforms)
    stances(p) = "$(p.key)_stances"
    add_stance(p, condition) = when(
        [condition, set("is_key_in_global_variable_map", block(set("name", stances(p)), set("target", "scope:judged_resolution")))],
        set("add", "\"global_variable_map($(stances(p))|scope:judged_resolution)\""),
    )
    return [
        Definition("scope:platform, scope:judged_resolution", "bpm_platform_stance",
            block(set("value", 0), (add_stance(p, set("scope:platform", flag(p))) for p in platforms)...)),
        Definition("this = lobby, scope:judged_resolution", "bpm_lobby_judged_resolution_stance",
            block(set("value", 0), (add_stance(p, set("$(p.key)_is_adopted", true)) for p in platforms)...)),
    ]
end

# The lists and maps are read by the GUI, and by the triggers in bpm_organization_triggers.txt.
function setup_data(resolutions, platforms)
    items = Field[]
    function list(name, keys)
        push!(items, set("clear_global_variable_list", name))
        append!(items, set("add_to_global_variable_list", block(set("name", name), set("target", "flag:$key"))) for key in keys)
    end
    function map(name, entries)
        push!(items, set("clear_global_variable_map", name))
        append!(items, set("add_to_global_variable_map", block(set("name", name), set("key", "flag:$key"), set("value", value)))
            for (key, value) in entries)
    end
    map("bpm_resolution_categories", [r.key => "flag:$(r.category)" for r in contested_of(resolutions)])
    for c in core_of(resolutions)
        isempty(c.contested) || list("$(c.key)_categories", opened_categories(c, resolutions))
    end
    for category in categories_of(resolutions)
        list(category, keys_of(members_of(category, resolutions)))
    end
    list("bpm_platforms", keys_of(platforms))
    for p in platforms
        stances = [key => amount for (level, amount) in STANCE_LEVELS for key in p.stances[level]]
        list("$(p.key)_categories", categories_of(filter(r -> r.key in first.(stances), resolutions)))
        map("$(p.key)_stances", stances)
    end
    return Block(Any[items...])
end

function effect_definitions(resolutions, platforms)
    contested = contested_of(resolutions)
    monthly = filter(r -> !isempty(r.monthly_effect.items), resolutions)
    consider(r) = when(
        [any_of([[has_core(c)] for c in openers_of(r, resolutions)]).items..., set("$(r.key)_possible", true)],
        set("bpm_consider_resolution_for_debate", block(set("resolution", r.key))),
    )
    run_monthly(r) = when([r.core ? has_core(r) : passed(r)], r.monthly_effect.items...)
    changing(effect) = block((
        when([is_resolution([r.key])], effect(r).items...) for r in contested if !isempty(effect(r).items)
    )...)
    return [
        Definition("", "bpm_setup_resolution_and_platform_data", setup_data(resolutions, platforms)),
        Definition("this = organization, scope:organization", "bpm_consider_resolutions_for_debate",
            block((consider(r) for r in contested)...)),
        Definition("this = organization, scope:organization", "bpm_run_monthly_effects_of_resolutions",
            block((run_monthly(r) for r in monthly)...)),
        Definition("this = organization, scope:organization, scope:resolution", "bpm_resolution_on_pass",
            changing(r -> r.on_pass)),
        Definition("this = organization, scope:organization, scope:resolution", "bpm_resolution_on_repeal",
            changing(r -> r.on_repeal)),
    ]
end

icon_definition(key, icon) = Definition("", key, block(set("icon", icon), set("background_texture", ICON_BACKGROUND)))
icon_definitions(resolutions, platforms) = [icon_definition(d.key, d.icon) for d in vcat(resolutions, platforms)]

# ================================ Writing ================================

# The GUI builds keys from flag names, so a flag name must be localized as itself.
function render_localization(resolutions, platforms)
    lines = ["l_english:"]
    append!(lines, " $(d.key): \"$(d.key)\"" for d in vcat(resolutions, platforms))
    append!(lines, " $category: \"$category\"" for category in categories_of(resolutions))
    append!(lines, " $(single_category(r.key))_name: \"\$BPM_SINGLE_RESOLUTION_CATEGORY\$\""
        for r in contested_of(resolutions) if r.category == single_category(r.key))
    return "\ufeff" * join(lines, "\n") * "\n"
end

function generate(folder, mod)
    isdir(joinpath(mod, "common")) || fail("$mod is not a mod folder")
    resolutions = load_definitions(build_resolution, joinpath(folder, "resolutions"))
    platforms = load_definitions(build_platform, joinpath(folder, "platforms"))
    check_references(resolutions, platforms)
    outputs = [
        ("common/scripted_triggers/bpm_resolutions_generated_triggers.txt", render(trigger_definitions(resolutions, platforms))),
        ("common/script_values/bpm_resolutions_generated_values.txt", render(value_definitions(platforms))),
        ("common/scripted_effects/bpm_resolutions_generated_effects.txt", render(effect_definitions(resolutions, platforms))),
        ("common/institutions/bpm_resolutions_generated_icons.txt", render(icon_definitions(resolutions, platforms))),
        ("localization/english/$GENERATED_LOCALIZATION", render_localization(resolutions, platforms)),
    ]
    for (name, text) in outputs
        path = joinpath(mod, split(name, '/')...)
        write(path, text)
        println("wrote ", relpath(path))
    end
    println(length(resolutions), " resolution(s): ", join((r.key for r in resolutions), ", "))
    println(length(platforms), " platform(s): ", join((p.key for p in platforms), ", "))
    for r in contested_of(resolutions)
        isempty(openers_of(r, resolutions)) && println(stderr, "warning: no core resolution opens ", r.key)
    end
    known = localized_keys(mod)
    needed = [
        ("$(d.key)$suffix" for d in vcat(resolutions, platforms) for suffix in ("_name", "_desc"))...,
        ("$(category)_name" for category in categories_of(resolutions))...,
    ]
    for key in needed
        key in known || println(stderr, "warning: no English localization for ", key)
    end
end

function main(args)
    length(args) <= 2 || fail("usage: generate_resolutions.jl [organizations folder] [mod folder]")
    folder = length(args) >= 1 ? args[1] : joinpath(REPO, "organizations")
    mod = length(args) >= 2 ? args[2] : joinpath(REPO, "better-politics-mod")
    generate(folder, mod)
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    try
        ResolutionGenerator.main(ARGS)
    catch e
        e isa ResolutionGenerator.ScriptError || rethrow()
        println(stderr, "error: ", e.message)
        exit(1)
    end
end
