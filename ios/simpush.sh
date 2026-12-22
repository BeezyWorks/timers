#!/bin/sh
# Simulated push: simpush.sh <simulator id> <app device id> set|stop <timer uuid> [seconds]
END=$(( ($(date +%s) + ${5:-120}) * 1000 ))
printf '{"aps":{"alert":{"title":"Pushed","body":"original text"},"mutable-content":1,"content-available":1},"timer":{"action":"%s","id":"%s","label":"Pushed","endsAt":%s,"deviceId":"%s"}}' \
  "$3" "$4" "$END" "$2" | xcrun simctl push "$1" com.beezyworks.timerstest -
