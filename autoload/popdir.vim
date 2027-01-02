vim9script

# File: popdir.vim
# Description: Directory browser in popup window.
# Author: Teppei Hamada <temada@gmail.com>
# Version: 0.1

const POPDIR_DEFAULT_OPTIONS: dict<any> = {
    show_hidden: false,
    hidden_pattern: '^\.',
    maxheight: 40,
    minheight: 30,
    minwidth: 26,
    yank_register: '',
}

export def Open(path: string = ''): void
    var dirpath = path
    if empty(dirpath)
        const curpath = expand('%:p')
        if empty(curpath)
            dirpath = getcwd()
        else
            dirpath = Parent(curpath)
        endif
    endif

    dirpath = TrimSlash(fnamemodify(dirpath, ':p'))
    const ftype = getftype(dirpath)
    if empty(ftype)
        ShowError($'No such file or directory: {dirpath}')
        return
    endif

    var fname = ''
    if ftype != 'dir'
        fname = fnamemodify(dirpath, ':t')
        dirpath = Parent(dirpath)
    endif

    final options: dict<any> = copy(POPDIR_DEFAULT_OPTIONS)
    if exists('g:popdir_options')
        extend(options, g:popdir_options)
    endif

    const file_infos = ListDir(dirpath, options.show_hidden, options.hidden_pattern)
    const display_names = DisplayNames(file_infos)
    const winid = popup_menu(display_names, {
        maxheight: options.maxheight,
        minheight: options.minheight,
        minwidth: options.minwidth,
        pos: 'topleft',
        line: 'cursor+1',
        col: 'cursor+1',
        title: Title(dirpath),
        callback: Callback,
        filter: Filter,
    })

    const state = State.new(winid, dirpath, file_infos, options.show_hidden, options.hidden_pattern,
                            options.yank_register)
    SetState(winid, state)

    if !empty(fname)
        FindAndMove(state, fname)
    endif
enddef

enum Direction
    Forward(''),
    Backward('b')

    var search_flag: string

    def Opposite(): Direction
        if this is Direction.Forward
            return Direction.Backward
        else
            return Direction.Forward
        endif
    enddef
endenum

class FileInfo
    var parent: string
    var name: string
    var ftype: string

    def Path(): string
        return $'{this.parent}/{this.name}'
    enddef

    def DisplayName(): string
        return this.name .. this.Suffix()
    enddef

    def Suffix(): string
        if this.ftype == 'dir'
            return '/'
        elseif this.ftype == 'link'
            return $'@ -> {resolve(this.Path())}'
        elseif this.ftype == 'socket'
            return '='
        elseif this.ftype == 'fifo'
            return '|'
        else
            return ''
        endif
    enddef

    def Resolve(): FileInfo
        if this.ftype == 'link'
            const path = resolve(this.Path())
            const dirpath = Parent(path)
            const name = fnamemodify(path, ':t')
            const ftype = getftype(path)
            return FileInfo.new(dirpath, name, ftype)
        else
            return this
        endif
    enddef
endclass

class State
    var winid: number
    var dirpath: string
    var prev_dirpath: string
    var file_infos: list<FileInfo>
    var current: FileInfo
    var key_stack: list<string>
    var show_hidden: bool
    var show_size: bool
    var hidden_pattern: string
    var search: tuple<string, Direction>
    var yank_register: string

    def new(this.winid, this.dirpath, this.file_infos, this.show_hidden, this.hidden_pattern,
            this.yank_register)
    enddef

    def SetDirPath(dirpath: string): void
        this.prev_dirpath = this.dirpath
        this.dirpath = dirpath
    enddef

    def SetFileInfos(file_infos: list<FileInfo>): void
        this.file_infos = file_infos
    enddef

    def SetCurrent(index: number): void
        this.current = this.file_infos[index]
    enddef

    def UnsetCurrent(): void
        this.current = null_object
    enddef

    def HasCurrent(): bool
        return this.current != null_object
    enddef

    def ClearKeyStack(): void
        this.key_stack = []
    enddef

    def PeekKeyStack(): string
        return get(this.key_stack, -1, '')
    enddef

    def NumArg(): number
        return str2nr(join(this.key_stack, ''))
    enddef

    def SetShowHidden(show_hidden: bool): void
        this.show_hidden = show_hidden
    enddef

    def SetShowSize(show_size: bool): void
        this.show_size = show_size
    enddef

    def SetSearch(pattern: string, direction: Direction): void
        this.search = (pattern, direction)
    enddef
endclass

def SetState(winid: number, state: State): void
    setwinvar(winid, 'state', state)
enddef

def GetState(winid: number): State
    final state = getwinvar(winid, 'state', null)
    if state == null
        throw $'failed to get state: winid={winid}'
    endif

    const lnum = line('.', winid)
    if lnum == 0
        throw $'failed to get line number from the popup: winid={winid}'
    endif

    if len(state.file_infos) > 0
        state.SetCurrent(lnum - 1)
    else
        state.UnsetCurrent()
    endif

    return state
enddef

def DisplayNames(file_infos: list<FileInfo>): list<string>
    return mapnew(file_infos, (_, fi) => fi.DisplayName())
enddef

const SIZE_UNITS: list<tuple<string, float>> = [
    ('T', pow(1024, 4)),
    ('G', pow(1024, 3)),
    ('M', pow(1024, 2)),
    ('K', pow(1024, 1)),
]

def ReadableSize(nbytes: number): string
    const sign = (nbytes < 0) ? '-' : ''
    const nbytes_abs = abs(nbytes)
    for [suffix, n] in SIZE_UNITS
        if nbytes_abs >= n
            return printf('%s%.1f%s', sign, nbytes_abs / n, suffix)
        endif
    endfor

    return $'{sign}{nbytes_abs}B'
enddef

def DisplayNamesWithSize(file_infos: list<FileInfo>): list<string>
    var max_name_len: number
    var max_size_len: number
    final pairs: list<tuple<string, string>> = []
    for finfo in file_infos
        const display_name = finfo.DisplayName()
        var size = ''
        if finfo.ftype == 'file'
            const num_size = getfsize(finfo.Path())
            if num_size >= 0
                size = ReadableSize(num_size)
            endif
            max_name_len = max([max_name_len, len(display_name)])
            max_size_len = max([max_size_len, len(size)])
        endif
        add(pairs, (display_name, size))
    endfor

    var lines: list<string>
    for [display_name, size] in pairs
        const line = printf('%-*s%8s%*s', max_name_len, display_name, ' ', max_size_len, size)
        add(lines, line)
    endfor

    return lines
enddef

def Parent(path: string): string
    return fnamemodify(path, ':h')
enddef

def Callback(winid: number, result: number): void
    ClearCommandLine()
enddef

def Title(path: string): string
    const path_tilde = fnamemodify(path, ':~')
    return $'  {path_tilde}  '
enddef

def TrimSlash(s: string): string
    return trim(s, '/', 2)
enddef

def Suffix(dirpath: string, name: string): string
    const path = $'{dirpath}/{name}'
    const ftype = getftype(path)
    if ftype == 'dir'
        return '/'
    elseif ftype == 'link'
        return $'@ -> {resolve(path)}'
    elseif ftype == 'socket'
        return '='
    elseif ftype == 'fifo'
        return '|'
    else
        return ''
    endif
enddef

def Compare(a: FileInfo, b: FileInfo): number
    const a_is_dir = a.ftype == 'dir'
    const b_is_dir = b.ftype == 'dir'

    if a_is_dir && !b_is_dir
        return -1
    elseif !a_is_dir && b_is_dir
        return 1
    endif

    if a.name == b.name
        return 0
    elseif a.name < b.name
        return -1
    else
        return 1
    endif
enddef

def ListDir(dirpath: string, hidden: bool, hidden_pattern: string): list<FileInfo>
    final finfos: list<FileInfo> = []
    for [i, name] in items(readdir(dirpath))
        const ftype = getftype($'{dirpath}/{name}')
        const finfo = FileInfo.new(dirpath, name, ftype)
        if hidden || name !~ hidden_pattern
            add(finfos, finfo)
        endif
    endfor

    return sort(finfos, Compare)
enddef

def Update(winid: number, dirpath: string): void
    if !isdirectory(dirpath)
        ShowError($'"{dirpath}" is not a directory')
        return
    endif

    const state = GetState(winid)
    const file_infos = ListDir(dirpath, state.show_hidden, state.hidden_pattern)
    state.SetDirPath(dirpath)
    state.SetFileInfos(file_infos)
    SetState(winid, state)

    const lines = state.show_size ? DisplayNamesWithSize(file_infos) : DisplayNames(file_infos)
    popup_settext(winid, lines)
    popup_setoptions(winid, { title: Title(dirpath) })
    win_execute(winid, 'vim9 cursor(1, 1)')
enddef

def ClearCommandLine(): void
    echo ''
enddef

def InputWithChdir(dirpath: string, prompt: string, text: string, completion: string): string
    const prev_dir = chdir(dirpath, 'window')
    if empty(prev_dir)
        return ''
    endif

    var result = ''
    try
        result = input(prompt, text, completion)
    finally
        chdir(prev_dir, 'window')
    endtry

    return result
enddef

const COMMAND_AS_IS = ['H', 'L', 'M', "\<C-F>", "\<C-B>"]
const COMMAND_SCROLL_CURSOR = ['z', 't', 'b']

def Filter(winid: number, key: string): bool
    if strtrans(key) == '<80><fd>`'
        return true
    endif

    ClearCommandLine()

    const state = GetState(winid)
    var keep_key_stack = false

    if key == "\<CR>" || key == "\<NL>" || key == "\<Space>"
        DoOpen(state)
    elseif key == '-'
         DoParentDir(state)
    elseif key == "\<Home>"
        # <Home>: Move to first line
        DoTop(state)
    elseif key == 'g' && state.PeekKeyStack() == 'g'
        # gg: Move to first line
        DoTop(state)
    elseif key == 'j' && state.PeekKeyStack() == 'g'
        # gj: 10 lines downward
        DoUpDown(state, 10)
    elseif key == 'k' && state.PeekKeyStack() == 'g'
        # gk: 10 lines upward
        DoUpDown(state, -10)
    elseif key == "\<End>"
        # <End>: Move to last line
        DoBottom(state)
    elseif key == 'G'
        # G: Move to last line if no <count>, or move to <count> line
        const num_arg = state.NumArg()
        if num_arg > 0
            DoGoToLine(state, num_arg)
        else
            DoBottom(state)
        endif
    elseif key == 'j' || key == 'J' || key == "\<Down>" || key == "\<C-N>"
        # j, J, <Down>, <C-N>: <count> lines downward
        # TODO: J を削除
        DoUpDown(state, 1)
    elseif key == 'k' || key == 'K' || key == "\<Up>" || key == "\<C-P>"
        # k: <count> lines upward
        # TODO: K を削除
        DoUpDown(state, -1)
    elseif index(COMMAND_AS_IS, key) >= 0
        # H: Line <count> from top of window
        # M: Middle line of window
        # L: Line <count> from bottom of window
        # <C-F>: Page down
        # <C-B>: Page up
        DoCommandAsIs(state, key)
    elseif index(COMMAND_SCROLL_CURSOR, key) >= 0 && state.PeekKeyStack() ==# 'z'
        # zz: Cursor line to center of window
        # zt: Cursor line to top of window
        # zb: Cursor line to bottom of window
        DoCursorRelativeScroll(state, key)
    elseif key == 'h'
        # h: Toggle display hidden files
        DoToggleHidden(state)
    elseif key == '%'
        # %: Create a new file and edit it
        DoNewFile(state)
    elseif key == 'D'
        DoDelete(state)
    elseif key == '~'
        # ~: Go to home directory
        DoHome(state)
    elseif key == '/'
        DoSearchForward(state)
    elseif key == '?'
        DoSearchBackward(state)
    elseif key == 'n'
        DoRepeatSearch(state)
    elseif key == 'N'
        DoRepeatSearchOpposite(state)
    elseif key == "\<C-L>"
        DoRefresh(state)
    elseif key == 'c'
        DoChangeDirectory(state)
    elseif key == 'p'
        DoPrevDir(state)
    elseif key == 'd'
        DoNewDir(state)
    elseif key == 'R'
        DoRename(state)
    elseif key == 'C'
        DoCopyFile(state)
    elseif key == 'r'
        DoView(state)
    elseif key == 'x' || key == 'X' || key == "\<Esc>" || key == "\<C-C>"
        # TODO: X, C-Cを削除
        DoClose(state)
    elseif key == 'i'
        DoToggleSize(state)
    elseif key == 's'
        DoSplit(state)
    elseif key == 'v'
        DoVSplit(state)
    elseif key == 'y'
        DoYankName(state)
    elseif key == 'Y'
        DoYankPath(state)
    elseif key =~ '[gz0-9]'
        add(state.key_stack, key)
        keep_key_stack = true
    endif

    if !keep_key_stack
        state.ClearKeyStack()
    endif

    return true
enddef

# TODO: echomsgの使用を検討
def ShowError(message: string): void
    echohl ErrorMsg
    echo message
    echohl None
enddef

def DoOpen(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current.Resolve()
    var path = finfo.Path()
    var ftype = finfo.ftype
    if ftype == 'file'
        popup_close(state.winid, -1)
        SafeEdit(path)
    elseif ftype == 'dir'
        Update(state.winid, path)
    endif
enddef

def RegexpEscape(s: string): string
    return substitute(s, '[\-\^\\.*$]', '\\&', 'g')
enddef

# Ref: https://thinca.hatenablog.com/entry/20090312/1236792602
# :help `=
def SafePath(path: string): string
    return $'`=''{path}''`'
enddef

def SafeEdit(path: string): void
    const safe = SafePath(path)
    execute $'silent edit {safe}'
enddef

def SafeView(path: string): void
    const safe = SafePath(path)
    execute $'silent view {safe}'
enddef

def SafeSplit(path: string): void
    const safe = SafePath(path)
    execute $'silent split {safe}'
enddef

def SafeVSplit(path: string): void
    const safe = SafePath(path)
    execute $'silent vsplit {safe}'
enddef

def DoParentDir(state: State): void
    const name = fnamemodify(state.dirpath, ':t')
    Update(state.winid, Parent(state.dirpath))
    FindAndMove(state, name)
enddef

def DoTop(state: State): void
    win_execute(state.winid, 'vim9 cursor(1, 1)')
enddef

def DoUpDown(state: State, n: number): void
    const count = state.NumArg() ?? 1
    const cur = line('.', state.winid)
    const lnum = max([1, cur + n * count])
    win_execute(state.winid, $'vim9 cursor({lnum}, 1)')
enddef

def DoBottom(state: State): void
    win_execute(state.winid, 'vim9 cursor("$", 1)')
enddef

def DoGoToLine(state: State, lnum: number): void
    win_execute(state.winid, $'vim9 cursor({lnum}, 1)')
enddef

def DoCommandAsIs(state: State, key: string): void
    const count = state.NumArg() ?? 1
    win_execute(state.winid, $':normal! {count}{key}')
enddef

def DoCursorRelativeScroll(state: State, key: string): void
    win_execute(state.winid, $':normal! z{key}')
enddef

def DoToggleHidden(state: State): void
    state.SetShowHidden(!state.show_hidden)
    Update(state.winid, state.dirpath)
enddef

def DoNewFile(state: State): void
    const name = trim(input('New file: '))
    if empty(name)
        return
    endif
    const path = $'{state.dirpath}/{name}'
    if !empty(glob(path))
        ShowError($'Failed to create a new file: "{path}" is already exists')
        return
    endif
    popup_close(state.winid, -1)
    SafeEdit(path)
enddef

def DoDelete(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current
    const ftype = finfo.ftype
    var kind = ''
    var flags = ''
    if ftype == 'file' || ftype == 'socket' || ftype == 'fifo'
        kind = ftype
    elseif ftype == 'link'
        kind = 'symlink'
    elseif ftype == 'dir'
        kind = 'directory'
        flags = 'd'
    endif

    const path = finfo.Path()
    const choice = confirm($'Delete the {kind}?: {path}', "&Yes\n&No", 2)
    if choice == 1
        const result = delete(path, flags)
        if result != 0
            # TODO: returnする
            ShowError($'Failed to delete the {kind}: {path}')
        endif
        Update(state.winid, state.dirpath)
    endif
enddef

def DoHome(state: State): void
    Update(state.winid, expand('~'))
enddef


def EscapeSingleQuote(s: string): string
    return substitute(s, "'", "''", 'g')
enddef

def EnsureMatchEndOfLine(pattern: string): string
    return trim(pattern, '$', 2) .. '.*$'
enddef

def Search(state: State, pattern: string, direction: Direction, flags: string): void
    state.SetSearch(pattern, direction)
    const ePattern = EscapeSingleQuote(EnsureMatchEndOfLine(pattern))
    const eFlags = EscapeSingleQuote(flags)
    const command = printf("vim9 search('%s', '%s')", ePattern, eFlags)
    win_execute(state.winid, command)
enddef

def DoSearchForward(state: State): void
    const pattern = input('/')
    if !empty(pattern)
        Search(state, pattern, Direction.Forward, '')
    endif
enddef

def DoSearchBackward(state: State): void
    const pattern = input('?')
    if !empty(pattern)
        Search(state, pattern, Direction.Backward, 'b')
    endif
enddef

def DoRepeatSearch(state: State): void
    if !empty(state.search)
        const [pattern, direction] = state.search
        const flag = direction.search_flag
        Search(state, pattern, direction, flag)
    endif
enddef

def DoRepeatSearchOpposite(state: State): void
    if !empty(state.search)
        const [pattern, direction] = state.search
        const flag = direction.Opposite().search_flag
        Search(state, pattern, direction, flag)
    endif
enddef

def DoRefresh(state: State): void
    Update(state.winid, state.dirpath)
enddef

def DoChangeDirectory(state: State): void
    var dirpath = trim(InputWithChdir(state.dirpath, 'Change directory: ', '', 'file'))
    if empty(dirpath)
        return
    endif

    if !isabsolutepath(dirpath)
        dirpath = $'{state.dirpath}/{dirpath}'
    endif

    dirpath = TrimSlash(fnamemodify(dirpath, ':p'))
    const ftype = getftype(dirpath)
    if empty(ftype)
        ShowError($'No such file or directory: {dirpath}')
        return
    endif

    var fname = ''
    if ftype != 'dir'
        fname = fnamemodify(dirpath, ':t')
        dirpath = Parent(dirpath)
    endif

    Update(state.winid, dirpath)

    if !empty(fname)
        FindAndMove(state, fname)
    endif
enddef

def DoPrevDir(state: State): void
    const prev_dirpath = state.prev_dirpath
    if empty(prev_dirpath)
        return
    endif
    if !isdirectory(prev_dirpath)
        ShowError($'No such directory: {prev_dirpath}')
        return
    endif
    Update(state.winid, prev_dirpath)
enddef

def DoNewDir(state: State): void
    const name = trim(input('New directory: '))
    if empty(name)
        return
    endif

    const path = $'{state.dirpath}/{name}'
    if !empty(glob(path))
        ShowError($'Failed to create directory: "{path}" is already exists')
        return
    endif

    const success = mkdir(path)
    if !success
        ShowError($'Failed to create directory: "{path}"')
        return
    endif

    Update(state.winid, state.dirpath)
    FindAndMove(state, name)
enddef

def DoRename(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current
    const ftype = finfo.ftype
    var kind = ''
    if ftype == 'file' || ftype == 'socket' || ftype == 'fifo'
        kind = ftype
    elseif ftype == 'link'
        kind = 'symlink'
    elseif ftype == 'dir'
        kind = 'directory'
    endif

    const from = finfo.Path()
    const to = trim(input($'Rename the {kind}: {from} -> ', from))
    if empty(to)
        return
    endif

    const result = rename(from, to)
    if result != 0
        ShowError($'Failed to rename {kind}: {from} -> {to}')
        return
    endif

    Update(state.winid, state.dirpath)

    if Parent(from) == Parent(to)
        const to_name = fnamemodify(to, ':t')
        FindAndMove(state, to_name)
    endif
enddef

def DoCopyFile(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current
    const ftype = finfo.ftype
    if ftype == 'dir'
        return
    endif

    const from = finfo.Path()
    const to = trim(input($'Copy the file: {from} -> ', from))
    if empty(to)
        return
    endif

    const success = filecopy(from, to)
    if !success
        ShowError($'Failed to copy file: {from} -> {to}')
        return
    endif

    Update(state.winid, state.dirpath)

    if Parent(from) == Parent(to)
        const to_name = fnamemodify(to, ':t')
        FindAndMove(state, to_name)
    endif
enddef

def FindAndMove(state: State, name: string): void
    const index = indexof(state.file_infos,  (i, finfo) => finfo.name == name)
    if index != -1
        win_execute(state.winid, $'vim9 cursor({index + 1}, 1)')
        state.SetCurrent(index)
    endif
enddef

# TODO: ファイル以外の場合は何もしない
def DoView(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current.Resolve()
    var path = finfo.Path()
    var ftype = finfo.ftype
    if ftype == 'file'
        popup_close(state.winid, -1)
        SafeView(path)
    elseif ftype == 'dir'
        Update(state.winid, path)
    endif
enddef

def DoClose(state: State): void
    popup_close(state.winid, -1)
enddef

def DoToggleSize(state: State): void
    const lnum = line('.', state.winid)
    state.SetShowSize(!state.show_size)
    Update(state.winid, state.dirpath)
    win_execute(state.winid, $'vim9 cursor({lnum}, 1)')
enddef

def DoSplit(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current.Resolve()
    if finfo.ftype == 'file'
        popup_close(state.winid, -1)
        SafeSplit(finfo.Path())
    endif
enddef

def DoVSplit(state: State): void
    if !state.HasCurrent()
        return
    endif

    const finfo = state.current.Resolve()
    if finfo.ftype == 'file'
        popup_close(state.winid, -1)
        SafeVSplit(finfo.Path())
    endif
enddef

def DoYankName(state: State): void
    if state.HasCurrent()
        setreg(state.yank_register, state.current.name)
    endif
enddef

def DoYankPath(state: State): void
    if state.HasCurrent()
        setreg(state.yank_register, state.current.Path())
    endif
enddef
