import os
import re
import subprocess

env = SConscript(os.environ.get("GODOT_CPP", ".tools/godot-cpp") + "/SConstruct")
env.Append(CXXFLAGS=["-O3"])
if env["platform"] == "android":
    env.Append(LINKFLAGS=["-Wl,-z,max-page-size=16384"])
build = "build/obj/" + env["suffix"][1:]
VariantDir(build, ".", duplicate=0)

opus = os.path.relpath(subprocess.check_output(["tools/fetch_opus.sh"], text=True).strip())
lists = {
    "opus_sources.mk": ["OPUS_SOURCES", "OPUS_SOURCES_FLOAT"],
    "celt_sources.mk": ["CELT_SOURCES"],
    "silk_sources.mk": ["SILK_SOURCES", "SILK_SOURCES_FLOAT"],
}
defines = ["OPUS_BUILD", "OPUS_EXPORT=", "VAR_ARRAYS", "HAVE_LRINT", "HAVE_LRINTF", "ENABLE_HARDENING"]
if env["arch"] == "arm64":
    lists["celt_sources.mk"].append("CELT_SOURCES_ARM_NEON_INTR")
    lists["silk_sources.mk"].append("SILK_SOURCES_ARM_NEON_INTR")
    defines += ["OPUS_ARM_MAY_HAVE_NEON_INTR", "OPUS_ARM_PRESUME_NEON_INTR", "OPUS_ARM_PRESUME_AARCH64_NEON_INTR"]
files = []
for name, variables in lists.items():
    with open(os.path.join(opus, name)) as f:
        text = f.read().replace("\\\n", " ")
    for variable in variables:
        files += re.search("^" + variable + r"\s*=(.*)$", text, re.M).group(1).split()
codec = env.Clone()
codec.Append(CPPDEFINES=defines, CCFLAGS=["-O3", "-w"])
codec.Prepend(CPPPATH=[opus + "/include", opus + "/celt", opus + "/silk", opus + "/silk/float", opus])
objects = [codec.SharedObject(build + "/" + opus + "/" + f) for f in files]

env.Append(CPPPATH=["core/src", "extension", opus + "/include"])
sources = [build + "/" + str(f) for f in Glob("core/src/*.cpp") + Glob("extension/*.cpp")]
if env["platform"] == "ios":
    sources += env.SharedObject(build + "/extension/session.mm", CCFLAGS=env["CCFLAGS"] + ["-fobjc-arc"])
name = "game/bin/libnightfelt" + env["suffix"]
if env["platform"] == "ios":
    library = env.StaticLibrary(name + ".a", sources + objects)
else:
    library = env.SharedLibrary(name + env["SHLIBSUFFIX"], sources + objects)
Default(library)
