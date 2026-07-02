cd /home/jamescklim/development/OpenLearning

pkill -f "opencode" 2>/dev/null || true
opencode web --hostname 0.0.0.0 --print-logs
