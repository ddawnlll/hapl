import { useEffect, useState } from 'react';

export default function Navigation() {
  const [scrolled, setScrolled] = useState(false);
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  useEffect(() => {
    const handleScroll = () => {
      setScrolled(window.scrollY > 50);
    };

    window.addEventListener('scroll', handleScroll, { passive: true });
    return () => window.removeEventListener('scroll', handleScroll);
  }, []);

  // Close mobile menu on resize to desktop
  useEffect(() => {
    const handleResize = () => {
      if (window.innerWidth >= 640 && mobileMenuOpen) {
        setMobileMenuOpen(false);
      }
    };
    window.addEventListener('resize', handleResize);
    return () => window.removeEventListener('resize', handleResize);
  }, [mobileMenuOpen]);

  // Prevent body scroll when menu is open
  useEffect(() => {
    if (mobileMenuOpen) {
      document.body.style.overflow = 'hidden';
    } else {
      document.body.style.overflow = '';
    }
    return () => {
      document.body.style.overflow = '';
    };
  }, [mobileMenuOpen]);

  const navLinks = [
    { href: '#docs', label: 'Docs', external: false },
    { href: 'https://github.com', label: 'GitHub', external: true },
  ];

  return (
    <>
      <nav
        className={`fixed top-0 left-0 right-0 z-50 px-4 sm:px-6 py-3 sm:py-4 transition-all duration-300 ease-out ${
          scrolled || mobileMenuOpen
            ? 'glass-dark shadow-lg'
            : 'bg-transparent'
        }`}
      >
        <div className="max-w-7xl mx-auto flex items-center justify-between">
          {/* Logo */}
          <a
            href="#"
            className="text-lg sm:text-xl font-bold text-white tracking-tight transition-colors duration-200 hover:text-accent z-10"
          >
            HAPL
          </a>

          {/* Desktop Links */}
          <div className="hidden sm:flex items-center gap-6 md:gap-8">
            {navLinks.map((link) => (
              <a
                key={link.href}
                href={link.href}
                target={link.external ? '_blank' : undefined}
                rel={link.external ? 'noopener noreferrer' : undefined}
                className="link-underline text-text-light/80 hover:text-white transition-colors duration-200 text-sm font-medium"
              >
                {link.label}
              </a>
            ))}
            <a
              href="#download"
              className="glass-card px-4 py-2 rounded-lg text-accent text-sm font-semibold transition-all duration-200 hover:bg-accent hover:text-primary-dark hover:shadow-[0_0_20px_rgba(0,217,255,0.4)]"
            >
              Download
            </a>
          </div>

          {/* Mobile Menu Button */}
          <button
            onClick={() => setMobileMenuOpen(!mobileMenuOpen)}
            className="sm:hidden relative w-10 h-10 flex items-center justify-center z-10 -mr-2"
            aria-label={mobileMenuOpen ? 'Close menu' : 'Open menu'}
            aria-expanded={mobileMenuOpen}
          >
            <div className="relative w-6 h-5">
              <span
                className={`absolute left-0 h-0.5 w-6 bg-white rounded-full transition-all duration-300 ease-out origin-center ${
                  mobileMenuOpen
                    ? 'top-1/2 -translate-y-1/2 rotate-45'
                    : 'top-0'
                }`}
              />
              <span
                className={`absolute left-0 top-1/2 -translate-y-1/2 h-0.5 w-6 bg-white rounded-full transition-all duration-200 ${
                  mobileMenuOpen ? 'opacity-0 scale-x-0' : 'opacity-100 scale-x-100'
                }`}
              />
              <span
                className={`absolute left-0 h-0.5 w-6 bg-white rounded-full transition-all duration-300 ease-out origin-center ${
                  mobileMenuOpen
                    ? 'top-1/2 -translate-y-1/2 -rotate-45'
                    : 'top-full -translate-y-full'
                }`}
              />
            </div>
          </button>
        </div>
      </nav>

      {/* Mobile Menu Overlay */}
      <div
        className={`fixed inset-0 z-40 sm:hidden transition-opacity duration-300 ${
          mobileMenuOpen
            ? 'opacity-100 pointer-events-auto'
            : 'opacity-0 pointer-events-none'
        }`}
      >
        {/* Backdrop */}
        <div
          className="absolute inset-0 bg-primary-dark/98 backdrop-blur-xl"
          onClick={() => setMobileMenuOpen(false)}
        />

        {/* Menu Content */}
        <div
          className={`absolute inset-x-0 top-16 p-6 transition-all duration-300 ease-out ${
            mobileMenuOpen
              ? 'opacity-100 translate-y-0'
              : 'opacity-0 -translate-y-8'
          }`}
        >
          <div className="flex flex-col gap-2">
            {navLinks.map((link, index) => (
              <a
                key={link.href}
                href={link.href}
                target={link.external ? '_blank' : undefined}
                rel={link.external ? 'noopener noreferrer' : undefined}
                onClick={() => setMobileMenuOpen(false)}
                className="text-text-light text-2xl font-medium py-4 border-b border-white/10 transition-all duration-200 hover:text-accent hover:pl-2"
                style={{ 
                  transitionDelay: mobileMenuOpen ? `${index * 75}ms` : '0ms',
                  opacity: mobileMenuOpen ? 1 : 0,
                  transform: mobileMenuOpen ? 'translateX(0)' : 'translateX(-20px)',
                }}
              >
                {link.label}
              </a>
            ))}
            <a
              href="#download"
              onClick={() => setMobileMenuOpen(false)}
              className="mt-6 btn-primary text-center py-4 text-lg"
              style={{ 
                transitionDelay: mobileMenuOpen ? `${navLinks.length * 75}ms` : '0ms',
                opacity: mobileMenuOpen ? 1 : 0,
                transform: mobileMenuOpen ? 'translateY(0)' : 'translateY(10px)',
                transition: 'all 0.3s ease-out',
              }}
            >
              Download
            </a>
          </div>
        </div>
      </div>
    </>
  );
}
