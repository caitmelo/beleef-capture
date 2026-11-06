type ProcessorNode = typeof import("@beleef/processor/node");

export function loadProcessorNode(): Promise<ProcessorNode> {
  return import(/* webpackIgnore: true */ "@beleef/processor/node");
}
