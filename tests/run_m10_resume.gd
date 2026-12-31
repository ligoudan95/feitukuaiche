extends 'res://tests/run_m10_tests.gd'

func _init() -> void:
    var args := OS.get_cmdline_user_args()
    if args.size() != 2 or not args[1].is_valid_identifier():
        quit(1)
        return
    var c := context()
    var path := 'user://m10_resume_'+args[1]
    var save = Save.new(c.db,path)
    var quoted_path := path+'.quote'
    if args[0] == 'write':
        var q: Dictionary = c.economy.preview('buy',{'id':'ammo','amount':7})
        check(c.economy.commit(q).ok,'跨进程写入交易')
        var f := FileAccess.open(quoted_path,FileAccess.WRITE)
        f.store_string(JSON.stringify(q))
        f.close()
        check(save.save_state(c.s).ok,'跨进程写入存档')
    else:
        var loaded: Dictionary = save.load_state()
        check(loaded.ok,'跨进程读取存档')
        if loaded.ok:
            var service = Economy.new()
            service.setup(c.db,loaded.state)
            var q: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(quoted_path))
            var before: Dictionary = loaded.state.duplicate(true)
            check(service.commit(q).ok and loaded.state == before,'重启后重提交易返回收据')
            check(loaded.state.inventory.ammo == 67 and loaded.state.inventory.credit == 286,'重启账单一致')
        for suffix in ['', '.tmp', '.bak', '.quote']:
            DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
    if failures == 0: print('M10 resume passed: '+args[0])
    quit(int(failures > 0))
