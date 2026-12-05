# Raw recording for the README GIF. Don't run this directly, use:
#
#   docs/make-demo.sh
#
# One full round (boo 23s): o o turns its head, ^ ^ at 6 s, > < with the open mouth at 12 s,
# heart eyes at 18 s, the timer ends at 23 s and the ghost falls asleep with z z Z.
# make-demo.sh cuts about two seconds of each face out of it and joins them through black.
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
Type "boo 23s"
Enter
Sleep 500ms
Show

Sleep 27.5s

Hide
Type "q"
Sleep 300ms
