import { useEffect, useRef } from 'react';
import Prism from 'prismjs';
import 'prismjs/themes/prism-tomorrow.css';

interface CodeBlockProps {
  code: string;
  language?: string;
  highlightLines?: number[];
}

export default function CodeBlock({ code, language = 'javascript', highlightLines = [] }: CodeBlockProps) {
  const codeRef = useRef<HTMLElement>(null);

  useEffect(() => {
    if (codeRef.current) {
      Prism.highlightElement(codeRef.current);
    }
  }, [code]);

  const lines = code.split('\n');

  return (
    <div className="relative group rounded-lg overflow-hidden bg-primary-dark border border-primary-light/30">
      {/* Copy button */}
      <button
        onClick={() => navigator.clipboard.writeText(code)}
        className="absolute top-3 right-3 opacity-0 group-hover:opacity-100 transition-opacity bg-primary-light/50 hover:bg-primary-light px-3 py-1.5 rounded text-xs text-text-light"
      >
        Copy
      </button>

      <pre className="p-6 overflow-x-auto text-sm md:text-base">
        <code ref={codeRef} className={`language-${language}`}>
          {lines.map((line, i) => (
            <span
              key={i}
              className={`block ${
                highlightLines.includes(i + 1)
                  ? 'bg-accent/10 border-l-2 border-accent -ml-6 pl-6'
                  : ''
              }`}
            >
              {line}
              {i < lines.length - 1 ? '\n' : ''}
            </span>
          ))}
        </code>
      </pre>
    </div>
  );
}
