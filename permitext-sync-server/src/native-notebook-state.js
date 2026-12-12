// Match BlockNote's presentation defaults to the server's saved document so
// acknowledging a save preserves the live selection and undo history.
export function nativeNotebookDocumentSnapshot(document) {
  const inline = node => {
    if (node.type === "permitextReference" && node.props?.conversationID === "") {
      const { conversationID, ...props } = node.props;
      return { ...node, props };
    }
    return node;
  };
  const blocks = values => values.map(block => {
    const result = { ...block };
    if (block.props?.lineSpacing === "normal") {
      const { lineSpacing, ...props } = block.props;
      result.props = props;
    }
    if (block.type === "table") {
      if (Array.isArray(block.content?.rows)) {
        result.content = {...block.content, rows: block.content.rows.map(row => ({
          ...row, cells: row.cells.map(cell => Array.isArray(cell) ? cell.map(inline)
            : Array.isArray(cell.content) ? {...cell, content: cell.content.map(inline)} : cell)
        }))};
      }
      result.props = {
        backgroundColor: "default", textColor: "default", textAlignment: "left", ...block.props
      };
    }
    if (Array.isArray(block.content)) result.content = block.content.map(inline);
    if (Array.isArray(block.children)) result.children = blocks(block.children);
    return result;
  });
  return { ...document, document: blocks(document.document || []) };
}
