import os

env = SConscript(os.environ.get("GODOT_CPP", ".tools/godot-cpp") + "/SConstruct")
env.Append(CPPPATH=["core/src", "extension"], CXXFLAGS=["-O3"])
if env["platform"] == "android":
    env.Append(LINKFLAGS=["-Wl,-z,max-page-size=16384"])
VariantDir("build/obj/" + env["suffix"][1:], ".", duplicate=0)
prefix = "build/obj/" + env["suffix"][1:] + "/"
sources = [prefix + str(f) for f in Glob("core/src/*.cpp") + Glob("extension/*.cpp")]
name = "game/bin/libnightfelt" + env["suffix"]
if env["platform"] == "ios":
    library = env.StaticLibrary(name + ".a", sources)
else:
    library = env.SharedLibrary(name + env["SHLIBSUFFIX"], sources)
Default(library)
