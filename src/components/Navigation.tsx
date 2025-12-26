import { useEffect, useState } from 'react';

export default function Navigation() {
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => {
    const handleScroll = () => {
      setScrolled(window.scrollY > 50);
    };

    window.addEventListener('scroll', handleScroll, { passive: true });
    return () => window.removeEventListener('scroll', handleScroll);
  }, []);

  return (
    <nav
      className={`fixed top-0 left-0 right-0 z-50 px-6 py-4 transition-all duration-500 ${
        scrolled
          ? 'glass-dark shadow-lg'
          : 'bg-transparent'
      }`}
    >
      <div className="max-w-7xl mx-auto flex items-center justify-between">
        {/* Logo */}
        <a
          href="#"
          className="group text-xl font-bold text-white tracking-tight transition-all duration-300 hover:text-accent"
        >
          <span className="inline-block transition-transform duration-300 group-hover:scale-110">
            HAPL
          </span>
        </a>

        {/* Links */}
        <div className="flex items-center gap-8">
          <a
            href="#docs"
            className="link-underline text-text-light/80 hover:text-white transition-colors text-sm font-medium"
          >
            Docs
          </a>
          <a
            href="https://github.com"
            target="_blank"
            rel="noopener noreferrer"
            className="link-underline text-text-light/80 hover:text-white transition-colors text-sm font-medium"
          >
            GitHub
          </a>
          <a
            href="#download"
            className="glass-card px-4 py-2 rounded-lg text-accent text-sm font-semibold transition-all duration-300 hover:bg-accent hover:text-primary-dark hover:shadow-[0_0_20px_rgba(0,217,255,0.4)]"
          >
            Download
          </a>
        </div>
      </div>
    </nav>
  );
}
