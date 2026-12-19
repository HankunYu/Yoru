"""Writes the files the SMB tests expect. Tests/SMBServerTests.swift knows this layout."""
import os
import struct
import sys

root = sys.argv[1]
media = os.path.join(root, "media")
public = os.path.join(root, "public")


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data)


# 24 MiB in which every 8 bytes are their own offset, big-endian: any range read back
# can be checked without the file at hand.
words = 24 * 1024 * 1024 // 8
write(os.path.join(media, "pattern.bin"), b"".join(struct.pack(">Q", index * 8) for index in range(words)))
write(os.path.join(media, "small.txt"), b"yoru\n")
write(os.path.join(media, ".hidden"), b"not listed\n")
write(os.path.join(media, "a/b/c/deep.txt"), b"deep\n")
write(os.path.join(media, "中文 目录/第 01 話 「夜」.srt"), "字幕\n".encode())
write(os.path.join(media, "中文 目录/🎬 film (2024) [1080p].txt"), b"film\n")
os.makedirs(os.path.join(media, "empty"))
for index in range(1200):
    write(os.path.join(media, "many", f"file-{index:04}.txt"), f"{index}\n".encode())

write(os.path.join(public, "hello.txt"), b"hello\n")
