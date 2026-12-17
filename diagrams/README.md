# Architecture views

[Operator boundaries](graphviz/operator-boundaries.dot) shows the target deployment and who supplies evidence. [Public copy selection](graphviz/public-copy-selection.dot) follows a single mirrored note from the signed fixture to one reader.

Render with Graphviz from the repository root.

```sh
mkdir -p build
dot -Tsvg diagrams/graphviz/operator-boundaries.dot -o build/operators.svg
dot -Tsvg diagrams/graphviz/public-copy-selection.dot -o build/selection.svg
```

Diagrams describe application architecture. See [delivery status](../docs/delivery.md) for executable coverage. Keep rendered files in the build directory.
