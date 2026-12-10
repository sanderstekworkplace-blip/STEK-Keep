# Commit ids before December 10, 2026

On December 10, 2026 the author address on eight commits from December 6 was replaced with the project’s no-reply address. Git names a commit by a hash of everything in it, the author line included, so those eight commits and every commit after them got a new id. `main`, `ci/keep-codeql` and the tags from `v1.0.4` on now point at the new ids. `v1.0.2`, `v1.0.3` and `gh-pages` did not change.

No file changed. Before the push, every commit was compared with the one it replaces: same files, same message, same author name, same dates.

What still carries the ids from before:

- `release-receipt.json` of RC 1.0.4 to RC 1.0.16, in its `sourceRevision` field.
- The release notes of those releases, where they name a commit.
- The folder the Windows installer makes for a version, which ends in the first seven characters of that id.

This table joins the two. A release was built from the files at its tag, and those are the same under either id.

| Tag | Id in the receipt | Id now |
| --- | --- | --- |
| `v1.0.4` | `27c4ba5f7619153c19065f4e48a697df46b5cb33` | `f9ac14784f6480882c16e945cf43e7dd40b299a9` |
| `v1.0.4-ubuntu` | `908d895bced010e42c87721ad9a9e328227e5946` | `435773a8ea5b1048463e9fcc6b5a86b6174cbb08` |
| `v1.0.4-ubuntu-deb1` | `f4f8f014c1d49272a9aeb5ab7b99b9c503c57296` | `dde7b877f4fe21246acc45c590e94f34469c2518` |
| `v1.0.5` | `b7f856d3786574e698512ffecd03768e8e6092f9` | `7c559d105596abee67ad85a126b55028eef610ce` |
| `v1.0.6` | `935a9b5799e2f0eb3014490ed301dc5f26266eea` | `7f04fefd68a27dc0b82144886202e08cbc35eb51` |
| `v1.0.7` | `98f21c5ab30918a14ddf45ed84ae1d92ffe3429d` | `7c9980a372fb9a91283db89179890fd9e6224750` |
| `v1.0.8` | `5c8b0fc3b460a3696f1c59a83f3c77338a926eb0` | `673ac7ee233baf8854571c3fe30aaaf84b6fff3c` |
| `v1.0.9` | `8ca56bc0494df0fe8b044a44ecfe8122db092fed` | `bf05a7e83afb47dcc90749c6196f298d38072dc7` |
| `v1.0.10` | `38a3c9e0a70fa25c6de51474f2cb35f192f01cbf` | `c0f895e28a49acc6fb843e2f5c80cd51849f8d0c` |
| `v1.0.11` | `eeb425d939abfe55f975eac81d470cc18b244562` | `243aea8c31dd2834cf1df55e3b379541ea4e39e5` |
| `v1.0.12` | `33bdb967d7c3cdaedbf2b256f93c1b15ed492d68` | `8f7eb3f68f5f3c42f4aa486bf17b3b6fb4eba0e2` |
| `v1.0.13` | `488b54dab4e30e6dd2379d39f26eae2337d58408` | `9cfc65f6889788eef93c71cb76da75f5290ba777` |
| `v1.0.14` | `8aad3b4f9814f17a5e24e7706411ba84b382fb19` | `e78e56b77c0b809c5a5eac1e2db11526f184269a` |
| `v1.0.15` | `52e3cecad6f8e63ee17205cbba947db05f835a5b` | `273172727a2f490bcfcec22a1c6408779b8a080c` |
| `v1.0.16` | `0c2d2309a8f0834ceef3cfcbb4bf6dc7d2525353` | `a2531169919f1af5d1536c18f2078072365cb29e` |

Receipts from RC 1.0.17 on name ids that are in this repository as written.
