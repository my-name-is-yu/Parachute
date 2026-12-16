on run argv
    if (count argv) is 0 then error "Supply an exact Virtual Windows menu path, or --list followed by a submenu path"
    set listItems to item 1 of argv is "--list"
    if listItems then
        if (count argv) is 1 then
            set argv to {}
        else
            set argv to items 2 thru -1 of argv
        end if
    end if
    tell application "System Events" to tell application process "Parachute"
        with timeout of 8 seconds
            set statusItem to menu bar item 1 of menu bar 1
            perform action "AXPress" of statusItem
            set rootMenu to menu 1 of statusItem
            try
                set selectedItem to menu item "Virtual Windows" of rootMenu
                perform action "AXPress" of selectedItem
                set currentMenu to menu 1 of selectedItem
                repeat with i from 1 to count argv
                    set labelText to item i of argv
                    set matches to every menu item of currentMenu whose name is labelText
                    if (count matches) is not 1 then error "Expected exactly one menu item named " & labelText
                    set selectedItem to item 1 of matches
                    if not (exists action "AXPress" of selectedItem) then error "Cannot press " & labelText
                    perform action "AXPress" of selectedItem
                    if listItems or i < (count argv) then set currentMenu to menu 1 of selectedItem
                end repeat
                if listItems then
                    set labels to name of every menu item of currentMenu
                    perform action "AXCancel" of rootMenu
                    return labels
                end if
            on error reason number code
                try
                    perform action "AXCancel" of rootMenu
                end try
                error reason number code
            end try
        end timeout
    end tell
end run
