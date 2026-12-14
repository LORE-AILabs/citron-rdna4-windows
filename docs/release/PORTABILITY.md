# Public repository portability and privacy

The repository must contain portable implementation and instructions, not an operator's workstation configuration. Provide model paths and the discrete Vulkan index explicitly; obtain the DRM card from local enumeration. Relative build paths and loopback URLs are portable. External comparison engines inherit device selection from the environment. Do not commit local environment files, private IPs, usernames or home/storage paths, device PCI addresses, serial numbers, credentials, raw logs, prompts or weights.

Keep anonymous hardware class, OS/driver versions, memory sizes, model hashes and aggregate benchmark timings as historical test evidence, not required configuration. Historical benchmark metadata deliberately omits local GPU enumeration. Compact evidence is allowlisted by the collector; review it before committing. Logs and metadata emitted during normal tests can contain local paths and must stay under ignored build directories until reviewed.

Run:

    ruby diagnostics/check-public-tree.rb
    ruby test/public_tree_test.rb

CI and release_check run the guard. It checks common textual patterns in the tracked working tree only; it does not prove absence of secrets, scan submodule contents, or erase existing Git history. Review any historical Git commits and external copies separately before representing the whole repository history as sanitized.

## Clean history policy

Do not merge or fetch legacy development history into this public repository. New publication starts from a root snapshot with upstream MIT attribution and pinned submodule links. Configure Git to use a GitHub-provided noreply email (or approved project bot identity). Never publish personal contact details or local author metadata. Keep legacy commit references as evidence labels only, not links to private work or old public objects. A history reset removes reachable ancestry from branch history, but cannot erase existing external clones, cached objects or old Actions metadata; verify hosting-side cleanup separately.

The CI public-history guard checks every ancestor of the candidate HEAD for a GitHub noreply author and committer address. It deliberately refuses shallow history. A noreply address does not conceal the public GitHub account or guarantee anonymity. This guard does not audit other branches, tags, GitHub caches, or third-party submodule histories.
