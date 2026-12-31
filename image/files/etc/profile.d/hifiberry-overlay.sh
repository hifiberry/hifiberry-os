if [ -t 1 ] && [ -e /run/hifiberry/overlay-active ]; then
    echo "The RAM overlay is on: changes outside the settings area are lost at the next restart."
    echo "Details: config-overlay status"
elif [ -t 1 ] && [ -e /persist/overlay-maintenance ]; then
    echo "Maintenance: the RAM overlay is off for now. When finished: sudo config-overlay on --restart"
fi
