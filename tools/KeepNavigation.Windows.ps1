# Dot-source this file and pass the PID of the Keep instance to navigate.
function Test-KeepDebugProduct($Version) {
    $Version.IsDebug -and $Version.ProductName -ceq 'keep_reconstruction_lab' -and
        $Version.CompanyName -ceq 'com.sanderstek' -and $Version.OriginalFilename -ieq 'Keep.exe'
}

function Invoke-KeepWindowsNavigation([string]$Request, [int]$ProcessId, [switch]$Lab) {
    $labWire = $Lab -and $Request.Length -le 32768 -and $Request -cmatch '\Alab [\x20-\x7e]+\z'
    if (!$labWire -and $Request -cnotmatch '\A(?:where|list|back|open [a-z0-9.-]{1,64})\z') {
        if ($Lab) { throw 'Use a navigation request or a printable ASCII lab request of at most 32768 bytes.' }
        throw 'Use where, list, back, or open followed by a destination ID.'
    }
    $target = Get-Process -Id $ProcessId -ErrorAction Stop
    try {
        $version = $target.MainModule.FileVersionInfo
        if ($Lab -and !(Test-KeepDebugProduct $version)) { throw "PID $ProcessId is not a Keep debug lab." }
        if ($target.ProcessName -ine 'Keep' -or $version.CompanyName -cne 'com.sanderstek' -or
            $version.OriginalFilename -ine 'Keep.exe' -or
            $version.ProductName -cnotin @('keep_reconstruction', 'keep_reconstruction_lab')) {
            throw "PID $ProcessId is not a Keep application."
        }
        if (-not ('KeepNavigationClient' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class KeepNavigationClient {
    const int CopyData = 0x4A, Timeout = 8000;
    delegate IntPtr WindowProc(IntPtr window, uint message, IntPtr sender, IntPtr data);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WindowClass {
        public uint style;
        public WindowProc procedure;
        public int classExtra, windowExtra;
        public IntPtr instance, icon, cursor, brush;
        public string menuName, className;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Packet { public UIntPtr tag; public int size; public IntPtr data; }
    [StructLayout(LayoutKind.Sequential)]
    struct Msg {
        public IntPtr window; public uint message; public UIntPtr wParam; public IntPtr lParam;
        public uint time; public int x, y; public uint privateData;
    }

    [DllImport("kernel32", CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string module);
    [DllImport("user32", CharSet=CharSet.Unicode, SetLastError=true)] static extern ushort RegisterClassW(ref WindowClass wc);
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern bool UnregisterClassW(string name, IntPtr instance);
    [DllImport("user32", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr CreateWindowExW(uint exStyle, string cls, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr parameter);
    [DllImport("user32")] static extern bool DestroyWindow(IntPtr window);
    [DllImport("user32")] static extern IntPtr DefWindowProcW(IntPtr window, uint msg, IntPtr sender, IntPtr data);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32", CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr window, StringBuilder name, int length);
    [DllImport("user32", SetLastError=true)] static extern IntPtr SendMessageTimeoutW(IntPtr window, uint msg, IntPtr sender, ref Packet data, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32", SetLastError=true)] static extern uint MsgWaitForMultipleObjectsEx(uint count, IntPtr handles, uint timeout, uint wakeMask, uint flags);
    [DllImport("user32")] static extern bool PeekMessageW(out Msg msg, IntPtr window, uint first, uint last, uint remove);

    public static string Send(IntPtr target, int processId, string request) {
        uint owner;
        var cls = new StringBuilder(80);
        if (target == IntPtr.Zero || GetWindowThreadProcessId(target, out owner) == 0 ||
            owner != processId || GetClassNameW(target, cls, cls.Capacity) == 0 ||
            cls.ToString() != "FLUTTER_RUNNER_WIN32_WINDOW")
            throw new InvalidOperationException("The specified Keep process has no ready runner window.");

        string response = null;
        var utf8 = new UTF8Encoding(false, true);
        var wc = new WindowClass { instance = GetModuleHandleW(null),
            className = "Keep.Navigation.Reply." + Guid.NewGuid().ToString("N") };
        wc.procedure = delegate(IntPtr hwnd, uint msg, IntPtr sender, IntPtr data) {
            if (msg != CopyData || sender != target || data == IntPtr.Zero)
                return DefWindowProcW(hwnd, msg, sender, data);
            var reply = (Packet)Marshal.PtrToStructure(data, typeof(Packet));
            if (reply.tag.ToUInt64() != 0x4B4E5231) return IntPtr.Zero;
            response = "";
            if (reply.size > 0 && reply.size <= 65536 && reply.data != IntPtr.Zero) {
                var bytes = new byte[reply.size];
                Marshal.Copy(reply.data, bytes, 0, bytes.Length);
                try { response = utf8.GetString(bytes); } catch (DecoderFallbackException) { }
            }
            return new IntPtr(1);
        };
        if (RegisterClassW(ref wc) == 0) throw new Win32Exception();
        IntPtr window = IntPtr.Zero;
        try {
            // HWND_MESSAGE creates an invisible endpoint scoped to this invocation.
            window = CreateWindowExW(0, wc.className, null, 0, 0, 0, 0, 0,
                new IntPtr(-3), IntPtr.Zero, wc.instance, IntPtr.Zero);
            if (window == IntPtr.Zero) throw new Win32Exception();
            var packet = new Packet { tag = (UIntPtr)0x4B4E5131, size = request.Length,
                data = Marshal.StringToHGlobalAnsi(request) }; // Route grammar is ASCII.
            var elapsed = Stopwatch.StartNew();
            try {
                UIntPtr accepted;
                if (SendMessageTimeoutW(target, CopyData, window, ref packet, 0x22, Timeout, out accepted) == IntPtr.Zero)
                    throw new TimeoutException("Keep did not receive the request before the timeout or its window closed.");
                if (accepted == UIntPtr.Zero) throw new InvalidOperationException("Keep declined the navigation request.");
            } finally { Marshal.FreeHGlobal(packet.data); }
            while (response == null) {
                long remaining = Timeout - elapsed.ElapsedMilliseconds;
                if (remaining <= 0) throw new TimeoutException("Dart did not acknowledge navigation within eight seconds.");
                // Wait for sent messages only. PeekMessage dispatches WM_COPYDATA;
                // it does not remove or dispatch the caller's queued keyboard input.
                uint wait = MsgWaitForMultipleObjectsEx(0, IntPtr.Zero, (uint)remaining, 0x40, 4);
                if (wait == uint.MaxValue) throw new Win32Exception();
                Msg message;
                PeekMessageW(out message, window, CopyData, CopyData, 0);
            }
            if (response.Length == 0) throw new InvalidOperationException("Keep returned no UTF-8 navigation acknowledgment.");
            return response;
        } finally {
            if (window != IntPtr.Zero) DestroyWindow(window);
            UnregisterClassW(wc.className, wc.instance);
            GC.KeepAlive(wc.procedure);
        }
    }
}
'@
        }
        [KeepNavigationClient]::Send($target.MainWindowHandle, $ProcessId, $Request)
    } finally {
        $target.Dispose()
    }
}

function Invoke-KeepWindowsLab {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('launch','close','reopen','identity','request')][string]$Operation,
        [string]$Request,
        [ValidateRange(0,2147483647)][int]$ProcessId
    )
    $ErrorActionPreference = 'Stop'
    $exe = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../build/windows/x64/runner/Debug/Keep.exe'))
    $target = $null
    $mutex = $null
    $locked = $false
    try {
        if ($Operation -in @('launch','close','reopen')) {
            # All checkout builds share the Windows lab application-support directory.
            $mutex = [Threading.Mutex]::new($false,'Local\SandersTek.Keep.Lab.Lifecycle')
            try { $locked = $mutex.WaitOne(25000) } catch [Threading.AbandonedMutexException] { $locked = $true }
            if (!$locked) { throw 'Another Windows lab launch or close is still in progress.' }
        }
        if ($ProcessId) {
            $target = Get-Process -Id $ProcessId
            if ($target.ProcessName -ine 'Keep' -or !(Test-KeepDebugProduct $target.MainModule.FileVersionInfo)) {
                throw "PID $ProcessId is not a Keep debug lab."
            }
            $exe = $target.MainModule.FileName
        } else {
            $labs = @(Get-Process -Name Keep -ErrorAction SilentlyContinue | Where-Object {
                Test-KeepDebugProduct $_.MainModule.FileVersionInfo
            })
            $here = @($labs | Where-Object { $_.Path -ieq $exe })
            if ($here.Count -gt 1) { throw "Select a Windows lab PID using -ProcessId: $($here.Id -join ', ')." }
            if ($here.Count -eq 1) {
                $target = $here[0]
            } elseif ($labs.Count -and $Operation -in @('launch','reopen')) {
                throw "Another checkout has a running Windows lab. Select -ProcessId from: $($labs.Id -join ', ')."
            }
        }
        if (!$target -and $Operation -eq 'close') { return 'OK closed' }
        if (!$target -and $Operation -notin @('launch','reopen')) {
            throw "No matching Windows lab is running. Launch this checkout's lab first or select -ProcessId."
        }
        if ($Operation -eq 'request') {
            return Invoke-KeepWindowsNavigation -Lab -Request $Request -ProcessId $target.Id
        }
        if ($Operation -eq 'identity') {
            $directory = Split-Path -Parent $exe
            $data = Join-Path $directory 'data'
            if (!(Test-Path -LiteralPath (Join-Path $data 'flutter_assets/kernel_blob.bin') -PathType Leaf)) {
                throw 'The selected debug build is missing its Dart kernel.'
            }
            # SHA-256 of sorted UTF-8 "relative/path TAB content-SHA256 LF"
            # entries for all runtime binaries, the Dart kernel and bundled assets.
            $files = @(Get-ChildItem -LiteralPath $directory -File | Where-Object Extension -in @('.exe','.dll'))
            $files += @(Get-ChildItem -LiteralPath $data -File -Recurse)
            [string[]]$names = foreach ($file in $files) { [IO.Path]::GetRelativePath($directory,$file.FullName).Replace('\','/') }
            [Array]::Sort($names,[StringComparer]::Ordinal)
            $manifest = [Text.StringBuilder]::new()
            foreach ($name in $names) {
                $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $directory $name)).Hash.ToLowerInvariant()
                $null = $manifest.Append($name).Append([char]9).Append($hash).Append([char]10)
            }
            $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($manifest.ToString()))).ToLowerInvariant()
            return @('platform=windows',"host=$([Environment]::MachineName)","pid=$($target.Id)","executable=$exe",
                "version=$($target.MainModule.FileVersionInfo.FileVersion)","sha256=$digest") -join [char]10
        }
        if ($target -and $Operation -in @('close','reopen')) {
            $settled = Invoke-KeepWindowsNavigation -Lab -Request 'lab settle' -ProcessId $target.Id
            if ($settled -cnotmatch '\AOK(?:\s|\z)') { throw "Lab stayed open. $settled" }
            if (!$target.CloseMainWindow() -or !$target.WaitForExit(10000)) {
                throw "The Windows lab PID $($target.Id) did not close. Check its window before retrying."
            }
            if ($Operation -eq 'close') { return "OK closed pid=$($target.Id)" }
            $target.Dispose()
            $target = $null
        }
        if (!$target) {
            if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Build the Windows debug lab first. Missing $exe" }
            if (!(Test-KeepDebugProduct ([Diagnostics.FileVersionInfo]::GetVersionInfo($exe)))) {
                throw "The selected executable is not a Keep debug lab: $exe"
            }
            $target = Start-Process -FilePath $exe -ArgumentList '--lab-background' -WindowStyle Hidden -WorkingDirectory (Split-Path -Parent $exe) -PassThru
        }
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        $status = 'Waiting for the Keep runner window.'
        do {
            $target.Refresh()
            if ($target.HasExited) { throw "Windows lab exited during startup with code $($target.ExitCode)." }
            if ($target.MainWindowHandle -ne [IntPtr]::Zero) {
                $status = Invoke-KeepWindowsNavigation -Lab -Request 'where' -ProcessId $target.Id
                if ($status -cmatch '\AOK (.+)\z') { return "OK pid=$($target.Id) location=$($Matches[1])" }
                if ($status -cne 'ERROR Keep is opening its vault') { throw $status }
            }
            $null = $target.WaitForExit(100)
        } while ($deadline.ElapsedMilliseconds -lt 20000)
        throw "Windows lab PID $($target.Id) did not become ready. $status"
    } finally {
        if ($target) { $target.Dispose() }
        if ($locked) { $mutex.ReleaseMutex() }
        if ($mutex) { $mutex.Dispose() }
    }
}
