# Puts the questions of lab/app.swift into a test build. Called by build.sh inside the sources, and only when LAB is set.
cat "$1/lab/app.swift" >> iina/ProMagic.swift
perl -0pi -e 's/(    ProMagnet\.shared\.install\(\)\n)/$1    ProLab.start()\n/' iina/AppDelegate.swift
grep -n "ProLab.start" iina/AppDelegate.swift
