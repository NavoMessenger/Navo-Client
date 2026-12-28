// One managed workspace per invocation. Never retry without AppContainer.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <aclapi.h>
#include <userenv.h>
#include <objbase.h>
#include <cstdio>
#include <cwchar>
#include <string>
#include <vector>

namespace {
struct Handle {
  HANDLE value = nullptr;
  ~Handle() {
    if (value && value != INVALID_HANDLE_VALUE) CloseHandle(value);
  }
};

struct Container {
  wchar_t name[64]{};
  PSID sid = nullptr;
  Handle root;
  bool granted = false;
  // Change only this unique SID's entry. Never replace the original DACL
  // with a snapshot that would roll back concurrent user changes.
  bool edit(ACCESS_MODE mode) {
    PACL previous = nullptr, next = nullptr;
    PSECURITY_DESCRIPTOR descriptor = nullptr;
    if (GetSecurityInfo(root.value, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                        nullptr, nullptr, &previous, nullptr, &descriptor) !=
        ERROR_SUCCESS) return false;
    EXPLICIT_ACCESSW ace{};
    ace.grfAccessPermissions = FILE_GENERIC_READ | FILE_GENERIC_WRITE |
                               FILE_GENERIC_EXECUTE | FILE_DELETE_CHILD;
    ace.grfAccessMode = mode;
    ace.grfInheritance = SUB_CONTAINERS_AND_OBJECTS_INHERIT;
    BuildTrusteeWithSidW(&ace.Trustee, sid);
    bool ok = previous && SetEntriesInAclW(1, &ace, previous, &next) == ERROR_SUCCESS &&
        SetSecurityInfo(root.value, SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                        nullptr, nullptr, next, nullptr) == ERROR_SUCCESS;
    LocalFree(next);
    LocalFree(descriptor);
    return ok;
  }
  bool create(const wchar_t* folder) {
    GUID id{};
    if (FAILED(CoCreateGuid(&id))) return false;
    swprintf_s(name, 64, L"Navo.Work.%08x%04x%04x%02x%02x%02x%02x",
               static_cast<unsigned>(id.Data1), id.Data2, id.Data3,
               id.Data4[0], id.Data4[1], id.Data4[2], id.Data4[3]);
    if (FAILED(CreateAppContainerProfile(name, name, name, nullptr, 0, &sid)))
      return false;
    if (!folder) return true;
    if (wcslen(folder) <= 3 || folder[1] != L':' || folder[2] != L'\\' ||
        wcschr(folder + 2, L':')) return false;
    wchar_t drive[] = {folder[0], L':', L'\\', 0};
    if (GetDriveTypeW(drive) != DRIVE_FIXED) return false;
    root.value = CreateFileW(folder, READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    BY_HANDLE_FILE_INFORMATION info{};
    if (!GetFileInformationByHandle(root.value, &info) ||
        !(info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ||
        (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    granted = edit(GRANT_ACCESS);
    return granted;
  }
  ~Container() {
    if (granted) edit(REVOKE_ACCESS);
    if (sid) {
      FreeSid(sid);
      DeleteAppContainerProfile(name);
    }
  }
};

struct Attributes {
  std::vector<BYTE> bytes;
  LPPROC_THREAD_ATTRIBUTE_LIST list = nullptr;
  bool init() {
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 4, 0, &size);
    if (!size) return false;
    bytes.resize(size);
    auto p = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(bytes.data());
    if (!InitializeProcThreadAttributeList(p, 4, 0, &size)) return false;
    list = p;
    return true;
  }
  ~Attributes() { if (list) DeleteProcThreadAttributeList(list); }
  bool set(DWORD_PTR key, void* ptr, SIZE_T size) {
    return UpdateProcThreadAttribute(list, 0, key, ptr, size, nullptr, nullptr) != 0;
  }
};

int run(int argc, wchar_t** argv) {
  const bool probe = argc == 2 && !wcscmp(argv[1], L"--probe");
  if (!probe && (argc != 4 || !*argv[3] ||
      wcsspn(argv[3], L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789+/=")
          != wcslen(argv[3]))) return 125;
  wchar_t sys[MAX_PATH]{};
  const UINT n = GetSystemDirectoryW(sys, MAX_PATH);
  if (!n || n >= MAX_PATH) return 125;
  const auto exe = std::wstring(sys) + L"\\WindowsPowerShell\\v1.0\\powershell.exe";
  auto cmd = L"\"" + exe + L"\" -NoProfile -NonInteractive -NoLogo ";
  cmd += probe ? L"-Command \"exit 0\"" : std::wstring(L"-EncodedCommand ") + argv[3];
  Container box;
  if (!box.create(probe ? nullptr : argv[1])) return 125;
  Handle job{CreateJobObjectW(nullptr, nullptr)};
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
  limits.BasicLimitInformation.ActiveProcessLimit = 16;
  if (!job.value || !SetInformationJobObject(job.value, JobObjectExtendedLimitInformation,
                                           &limits, sizeof(limits))) return 125;
  SECURITY_CAPABILITIES caps{};
  caps.AppContainerSid = box.sid;
  DWORD policy = PROCESS_CREATION_ALL_APPLICATION_PACKAGES_OPT_OUT;
  STARTUPINFOEXW start{};
  start.StartupInfo.cb = sizeof(start);
  start.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
  HANDLE pipes[] = {GetStdHandle(STD_INPUT_HANDLE), GetStdHandle(STD_OUTPUT_HANDLE),
                    GetStdHandle(STD_ERROR_HANDLE)};
  for (auto pipe : pipes) {
    if (!SetHandleInformation(pipe, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)) return 125;
  }
  start.StartupInfo.hStdInput = pipes[0];
  start.StartupInfo.hStdOutput = pipes[1];
  start.StartupInfo.hStdError = pipes[2];
  Attributes attrs;
  if (!attrs.init() ||
      !attrs.set(PROC_THREAD_ATTRIBUTE_HANDLE_LIST, pipes, sizeof(pipes)) ||
      !attrs.set(PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &caps, sizeof(caps)) ||
      !attrs.set(PROC_THREAD_ATTRIBUTE_ALL_APPLICATION_PACKAGES_POLICY, &policy, sizeof(policy)) ||
      !attrs.set(PROC_THREAD_ATTRIBUTE_JOB_LIST, &job.value, sizeof(job.value))) return 125;
  start.lpAttributeList = attrs.list;
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(exe.c_str(), cmd.data(), nullptr, nullptr, TRUE,
                      EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW,
                      nullptr, probe ? sys : argv[2], &start.StartupInfo, &child)) return 125;
  CloseHandle(child.hThread);
  Handle process{child.hProcess};
  DWORD rc = 125;
  if (WaitForSingleObject(process.value, probe ? 12000 : INFINITE) == WAIT_OBJECT_0)
    GetExitCodeProcess(process.value, &rc);
  TerminateJobObject(job.value, 125);
  return static_cast<int>(rc);
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  const int code = run(argc, argv);
  if (code == 125) fputs("Navo workspace isolation unavailable\n", stderr);
  return code;
}
