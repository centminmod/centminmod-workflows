#!/usr/bin/expect -f
set timeout -1
spawn /usr/local/src/centminmod/centmin.sh
expect "Enter option"
send -- "15\r"
expect "Enter option"
send -- "24\r"
after 60000
# the exit asks to update the Centmin Mod git code when the branch moved during
# the run (or its repo url changed): answer n to keep testing the installed code
expect {
  "Do you want to update the Centmin Mod Git repo url" { send -- "n\r"; exp_continue }
  "Do you want to update your local Centmin Mod Git code" { send -- "n\r"; exp_continue }
  eof
}