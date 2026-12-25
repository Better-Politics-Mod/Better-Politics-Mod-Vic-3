# Usage: julia support-scripts/amendments/generate_amendment_parents.jl <game folder> [mod folder]
# Writes the effect that fills the global variable map bpm_amendment_parents (amendment_type -> parent law_type).

const BOM = "\ufeff"
const OUTPUT = joinpath("common", "scripted_effects", "bpm_amendment_parents_generated_effects.txt")

function amendment_files(game, mod)
    files = Dict{String, String}()
    for folder in (game, mod)
        path = joinpath(folder, "common", "amendments")
        isdir(path) || error("$path is not a folder")
        for name in readdir(path)
            endswith(name, ".txt") && (files[name] = joinpath(path, name))
        end
    end
    return [files[name] for name in sort!(collect(keys(files)))]
end

function read_parents!(parents, file)
    depth = 0
    amendment = ""
    for line in eachline(file)
        code = first(split(lstrip(line, BOM[1]), '#'))
        if depth == 0
            found = match(r"^\s*(?:(\w+):)?(\w+)\s*=\s*\{", code)
            if found !== nothing
                amendment = found[2]
                injected = found[1] !== nothing && occursin("INJECT", found[1])
                injected || delete!(parents, amendment)
            end
        elseif depth == 1
            found = match(r"^\s*parent\s*=\s*(\w+)", code)
            found === nothing || (parents[amendment] = found[1])
        end
        depth += count(==('{'), code) - count(==('}'), code)
    end
    depth == 0 || error("$file: unbalanced braces")
    return parents
end

function script(parents)
    io = IOBuffer()
    print(io, BOM, "bpm_fill_amendment_parents = {\n\tclear_global_variable_map = bpm_amendment_parents\n")
    for amendment in sort!(collect(keys(parents)))
        println(io, "\tadd_to_global_variable_map = { name = bpm_amendment_parents key = amendment_type:$amendment value = law_type:$(parents[amendment]) }")
    end
    print(io, "}\n")
    return String(take!(io))
end

function main(args)
    length(args) in (1, 2) || error("usage: generate_amendment_parents.jl <game folder> [mod folder]")
    mod = length(args) == 2 ? args[2] : "better-politics-mod"
    parents = foldl(read_parents!, amendment_files(args[1], mod); init = Dict{String, String}())
    isempty(parents) && error("no amendment with a parent law found")
    write(joinpath(mod, OUTPUT), script(parents))
    println("wrote $(length(parents)) amendment parents to $(joinpath(mod, OUTPUT))")
end

main(ARGS)
