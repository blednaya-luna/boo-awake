# Raw recording for the README GIF. Don't run this directly, use:
#
#   docs/make-demo.sh
#
# Timeline (boo 9s): the head turns to the side, the face changes from o o to ^ ^
# at 6 s, the timer ends at 9 s and the ghost falls asleep with z z Z.
# make-demo.sh then crossfades the end into the start so the GIF loops cleanly.
# Window is 100 x 40 cells.

Output docs/demo-raw.mp4

Set Shell "bash"
Set FontSize 14
Set Width 966
Set Height 704
Set Padding 20
Set Framerate 25

# Start boo off camera so the recording opens on the ghost, not on a shell prompt.
Hide
Type "boo 9s"
Enter
Sleep 500ms
Show

Sleep 13.2s

Hide
Type "q"
Sleep 300ms
