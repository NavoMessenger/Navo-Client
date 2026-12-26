"""Build a standalone probe, leaving the app and production patch manifest untouched."""
import pathlib, subprocess, shutil
here = pathlib.Path(__file__).resolve().parent
base = here.parents[1] / '.tdlib-build'
out = base / 'paid-probe'
src, build = out/'source', out/'build'
def run(*args):
    subprocess.run(args,check=True)
if not src.exists():
    run('git','clone','--local','--no-checkout',base/'td',src)
    run('git','-C',src,'checkout','03220f6b3043c6fd7785fbf0901d63f19ad19974')
patch = here/'probe.patch'
if subprocess.run(['git','-C',src,'apply','--reverse','--check',patch],stderr=subprocess.DEVNULL).returncode:
    run('git','-C',src,'apply',patch)
run('cmake','-S',src,'-B',build,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
    '-DCMAKE_CXX_FLAGS_RELEASE=-O0 -DNDEBUG','-DTD_ENABLE_LTO=OFF',
    '-DOPENSSL_ROOT_DIR=/opt/homebrew/opt/openssl@3')
run('cmake','--build',build,'--target','tdjson','-j8')
shutil.copyfile(build/'libtdjson.dylib',out/'probe.dylib')
