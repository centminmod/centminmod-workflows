#!/usr/bin/expect -f
set timeout -1
spawn /usr/local/src/centminmod/centmin.sh
expect "Enter option"
send -- "5\r"
expect "PHP Upgrade/Downgrade - Would you like to continue?"
send -- "y\r"
expect "Enter PHP Version number you want to upgrade/downgrade to"
send -- "7.3.33\r"
expect "Do you still want to continue?"
send -- "y\r"
expect "Do you want to use Zend OPcache"
send -- "\r"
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