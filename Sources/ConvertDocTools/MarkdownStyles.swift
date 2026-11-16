import Foundation

extension MarkdownHTML {
    static func css(for style: MarkdownStyle) -> String {
        switch style {
        case .clean:
            return """
            body{margin:0;padding:0;font:16px/1.65 -apple-system,"Helvetica Neue",Helvetica,sans-serif;color:#1d1d1f;background:#fff}
            article{padding:8px 4px}
            h1,h2,h3,h4,h5,h6{font-weight:650;line-height:1.25;margin:1.6em 0 .5em}
            h1{font-size:2em;letter-spacing:-.01em}h2{font-size:1.5em}h3{font-size:1.2em}h4,h5,h6{font-size:1em}
            h1:first-child{margin-top:0}
            p,ul,ol,pre,table,blockquote{margin:0 0 1em}
            a{color:#0a58ca;text-decoration:none}
            code{font:.88em ui-monospace,Menlo,monospace;background:#f2f2f4;padding:.1em .35em;border-radius:4px}
            pre{background:#f6f6f8;padding:12px 14px;border-radius:8px;overflow:hidden;white-space:pre-wrap}
            pre code{background:none;padding:0}
            blockquote{margin-left:0;padding-left:14px;border-left:3px solid #c9c9cf;color:#555}
            img{max-width:100%}
            hr{border:0;border-top:1px solid #d8d8dc;margin:1.6em 0}
            table{border-collapse:collapse;width:100%}
            th,td{border-bottom:1px solid #e1e1e5;padding:6px 10px}th{text-align:left;font-weight:600}
            """
        case .github:
            return """
            body{margin:0;padding:0;font:16px/1.5 -apple-system,"Segoe UI",Helvetica,Arial,sans-serif;color:#1f2328;background:#fff}
            h1,h2,h3,h4,h5,h6{font-weight:600;line-height:1.25;margin:24px 0 16px}
            h1,h2{padding-bottom:.3em;border-bottom:1px solid #d1d9e0}
            h1{font-size:2em}h2{font-size:1.5em}h3{font-size:1.25em}h4{font-size:1em}h5{font-size:.875em}h6{font-size:.85em;color:#59636e}
            h1:first-child{margin-top:0}
            p,ul,ol,pre,table,blockquote{margin:0 0 16px}
            ul,ol{padding-left:2em}
            a{color:#0969da;text-decoration:none}
            code{font:85% ui-monospace,SFMono-Regular,Menlo,monospace;background:#818b981f;padding:.2em .4em;border-radius:6px}
            pre{background:#f6f8fa;padding:16px;border-radius:6px;white-space:pre-wrap;font-size:85%;line-height:1.45}
            pre code{background:none;padding:0;font-size:100%}
            blockquote{margin-left:0;padding:0 1em;color:#59636e;border-left:.25em solid #d1d9e0}
            img{max-width:100%}
            hr{height:.25em;padding:0;margin:24px 0;background:#d1d9e0;border:0}
            table{border-collapse:collapse;width:100%}
            th,td{border:1px solid #d1d9e0;padding:6px 13px}th{font-weight:600;background:#f6f8fa}
            tr:nth-child(2n) td{background:#f6f8fa}
            """
        }
    }
}
