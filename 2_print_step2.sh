cat <<EOF

Initial navigation correction in solo, on all sweeps in fore/ and aft/:

1. change directory to fore/ or aft/ (need to do both)
2. open all sweeps in solo
3. run these commands on all sweeps ("First Sweep" to "Last Sweep")

    copy VEL to VG
    remove-aircraft-motion in VG
    copy VG to VR
    copy WIDTH to SW
    copy SQI to NCP

EOF