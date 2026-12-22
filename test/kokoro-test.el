;;; kokoro-test.el --- Tests for kokoro -*- lexical-binding: t; -*-

;; Run with:
;;   emacs -Q --batch -L .. -l kokoro-test.el -f ert-run-tests-batch-and-exit
;;
;; The speech server is replaced by a fake that records what is sent, so
;; neither Python nor a sound card is needed.  pdf-tools is not needed
;; either: PDF text is imitated with the text property it would carry.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org)
(require 'kokoro)

(defun kokoro-test--spans (text &optional mode)
  "The sentences of TEXT in MODE, as (STRING SAY)."
  (with-temp-buffer
    (insert text)
    (when mode (funcall mode))
    (let ((pos (point-min)) span out)
      (while (setq span (kokoro--next-sentence pos (point-max)))
        (push (list (buffer-substring-no-properties (nth 0 span) (nth 1 span)) (nth 2 span)) out)
        (setq pos (nth 1 span)))
      (nreverse out))))

(defun kokoro-test--sentences (text &optional mode)
  (mapcar #'car (kokoro-test--spans text mode)))

;;;; Sentences

(ert-deftest kokoro-test-sentences ()
  ;; A blank line ends a sentence; a single newline does not.
  (should (equal (kokoro-test--sentences "One here. Two there!  Three?\n\nHeading\n\nLast\nline")
                 '("One here." "Two there!" "Three?" "Heading" "Last\nline")))
  ;; Pieces without words are skipped.
  (should (equal (kokoro-test--sentences "-----\n\nWords. ...") '("Words.")))
  (should-not (kokoro-test--sentences "  \n\n  ")))

(ert-deftest kokoro-test-abbreviations ()
  (should (equal (kokoro-test--sentences
                  "Dr. Smith et al. found it, e.g. in Fig. 3. Then it ended.")
                 '("Dr. Smith et al. found it, e.g. in Fig. 3." "Then it ended.")))
  ;; Only the listed words, and with their case.
  (should (equal (kokoro-test--sentences "We saw dr. Who. Fine.")
                 '("We saw dr." "Who." "Fine."))))

(ert-deftest kokoro-test-long-sentence-is-cut ()
  (let* ((kokoro-max-chars 40)
         (parts (kokoro-test--sentences (mapconcat #'identity (make-list 30 "word") " "))))
    (should (> (length parts) 1))
    (should (cl-every (lambda (p) (<= (length p) 40)) parts))))

;;;; Skipping

(ert-deftest kokoro-test-skip-org ()
  (let ((spans (kokoro-test--spans
                (concat "#+title: Notes\n"
                        "* Heading\n"
                        ":PROPERTIES:\n:ID: 123\n:END:\n"
                        "Before the code.\n"
                        "#+begin_src python\nprint('hi. there.')\n#+end_src\n"
                        "| a | b |\n|---+---|\n| 1 | 2 |\n"
                        "# a comment\n"
                        "After the table.\n")
                #'org-mode)))
    (should (equal spans '(("* Heading" nil)
                           ("Before the code." nil)
                           ("#+begin_src python\nprint('hi. there.')\n#+end_src" "Code block.")
                           ("| a | b |\n|---+---|\n| 1 | 2 |\n" "Table.")
                           ("After the table." nil))))))

(ert-deftest kokoro-test-skip-markdown ()
  ;; markdown-mode is not loaded here: pretend text-mode is it.
  (let ((kokoro-skip-rules `((text-mode ,@(alist-get 'markdown-mode kokoro-skip-rules)))))
    (should (equal (kokoro-test--spans "Run this:\n```sh\nls -la. Done.\n```\nThat lists files.\n"
                                       #'text-mode)
                   '(("Run this:" nil)
                     ("```sh\nls -la. Done.\n```" "Code block.")
                     ("That lists files." nil))))))

(ert-deftest kokoro-test-no-skipping-elsewhere ()
  (should (equal (kokoro-test--sentences "| a | b |") '("| a | b |"))))

;;;; Text

(ert-deftest kokoro-test-text ()
  (should (equal (kokoro--text "See [[https://x.org][the site]] and [docs](http://a.b).")
                 "See the site and docs."))
  (should (equal (kokoro--text "A *bold* and =code= hyphen-\nated\nline.")
                 "A bold and code hyphenated line."))
  (should (equal (kokoro--text "Go to https://example.com/x now") "Go to link now")))

(ert-deftest kokoro-test-symbols ()
  (should (equal (kokoro--text "WBC 11×10⁹/L, platelets 150–400 ×10^9/L.")
                 "WBC 11 times 10 to the 9 per liter, platelets 150 to 400 times 10 to the 9 per liter."))
  (should (equal (kokoro--text "HR 72 beats/min; 38.5 °C; BP > 140/90, K+ <3.5.")
                 "HR 72 beats per minute; 38.5 degrees Celsius; BP greater than 140/90, K+ less than 3.5."))
  ;; References in superscript are left out; Greek letters and subscripts said.
  (should (equal (kokoro--text "β-blockers cut mortality¹²,¹³ and α₁ tone.²")
                 "beta-blockers cut mortality and alpha 1 tone."))
  (should (equal (kokoro--text "2 m² and 5 μg, ↑ TSH → ↓ T4, pH = 7.4 ± 0.1, HbA1c ≥ 6.5%.")
                 "2 square meters and 5 micrograms, increased TSH leads to decreased T4, pH equals 7.4 plus or minus 0.1, HbA1c greater than or equal to 6.5%."))
  ;; Dates are not ranges; a quote mark is not a comparison.
  (should (equal (kokoro--text "On 2026-10-27, read 5-10.") "On 2026-10-27, read 5 to 10."))
  (should (equal (kokoro--text "> Quoted line") "Quoted line")))

(ert-deftest kokoro-test-pronunciations ()
  (should (equal (kokoro--text "Give 5 mg p.o. b.i.d., e.g. with food.")
                 "Give 5 milligrams by mouth twice a day, for example with food."))
  (should (equal (kokoro--text "Glucose 90 mg/dL (vs. 110 mg/dL).")
                 "Glucose 90 milligrams per deciliter (versus 110 milligrams per deciliter)."))
  ;; Whole words only, with case.
  (should (equal (kokoro--text "The kgb and MG cars.") "The kgb and MG cars."))
  (let ((kokoro-pronunciations '(("PSA" . "P S A"))))
    (should (equal (kokoro--text "PSA rose.") "P S A rose."))))

(ert-deftest kokoro-test-text-functions-are-used ()
  (let ((kokoro-text-functions (list #'upcase)))
    (should (equal (kokoro--text "loud") "LOUD"))))

;;;; Reading with a fake server

(defmacro kokoro-test--with-fake-server (&rest body)
  "Run BODY with the server replaced; `sent' holds the messages sent."
  (declare (indent 0))
  `(let ((sent nil)
         (kokoro--ready t)
         (kokoro--session nil)
         (kokoro--pending nil)
         (kokoro--current nil)
         (kokoro--ui-buffer nil)
         (kokoro-lookahead 2))
     (cl-letf (((symbol-function 'kokoro--start) #'ignore)
               ((symbol-function 'kokoro--send) (lambda (msg) (push msg sent))))
       ,@body)))

(defun kokoro-test--speaks (sent)
  (cl-remove-if-not (lambda (m) (equal (plist-get m :cmd) "speak")) (reverse sent)))

(defun kokoro-test--spoken (sent)
  (mapcar (lambda (m) (plist-get m :text)) (kokoro-test--speaks sent)))

(defun kokoro-test--play (id)
  (kokoro--handle (list :event "start" :id id)))

(defun kokoro-test--finish-all ()
  (while kokoro--pending
    (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))))

(ert-deftest kokoro-test-reading-flow ()
  (kokoro-test--with-fake-server
    (with-temp-buffer
      (insert "First one. Second one. Third one. Fourth one.")
      (kokoro-read-buffer)
      ;; Only `kokoro-lookahead' sentences go out at first.
      (should (equal (kokoro-test--spoken sent) '("First one." "Second one.")))
      (let ((id (car (car kokoro--pending))))
        (kokoro-test--play id)
        (should (equal (buffer-substring (overlay-start kokoro--overlay) (overlay-end kokoro--overlay))
                       "First one."))
        (kokoro--handle (list :event "end" :id id)))
      (should (equal (kokoro-test--spoken sent) '("First one." "Second one." "Third one.")))
      ;; Skipping ahead stops the server and reads on after the sentence playing.
      (kokoro-test--play (car (car kokoro--pending)))
      (setq sent nil)
      (kokoro-next)
      (should (equal (plist-get (car (last sent)) :cmd) "stop"))
      (should (equal (kokoro-test--spoken sent) '("Third one." "Fourth one.")))
      (kokoro-test--finish-all)
      (should-not kokoro--session))))

(ert-deftest kokoro-test-stays-awake-while-reading ()
  (kokoro-test--with-fake-server
    (let ((kokoro-inhibit-sleep-command '("sleep" "100"))
          (kokoro--inhibitor nil))
      (unwind-protect
          (with-temp-buffer
            (insert "First one. Second one. Third one.")
            (kokoro-read-buffer)
            (should (process-live-p kokoro--inhibitor))
            (let ((proc kokoro--inhibitor))
              ;; Paused, the computer may sleep; resumed, it may not.
              (kokoro-pause)
              (should-not kokoro--inhibitor)
              (should-not (process-live-p proc)))
            (kokoro-pause)
            (should (process-live-p kokoro--inhibitor))
            ;; One process from page to page, the same after reading on.
            (let ((proc kokoro--inhibitor))
              (kokoro-test--play (car (car kokoro--pending)))
              (kokoro-next)
              (should (eq kokoro--inhibitor proc)))
            (kokoro-stop)
            (should-not kokoro--inhibitor)
            ;; Reading to the end lets it sleep too.
            (kokoro-read-buffer)
            (should (process-live-p kokoro--inhibitor))
            (kokoro-test--finish-all)
            (should-not kokoro--session)
            (should-not kokoro--inhibitor))
        (when (process-live-p kokoro--inhibitor)
          (delete-process kokoro--inhibitor))))))

(ert-deftest kokoro-test-sleep-timer ()
  (kokoro-test--with-fake-server
    (let ((kokoro--sleep-timer nil)
          (kokoro-inhibit-sleep-command nil))
      (unwind-protect
          (with-temp-buffer
            (insert "First one. Second one. Third one.")
            (kokoro-read-buffer)
            (kokoro-sleep-timer 20)
            (should (timerp kokoro--sleep-timer))
            (should (= (kokoro--sleep-timer-minutes) 20))
            (should (string-match-p "Stops in 20 min" (kokoro--header-line)))
            ;; Setting it again replaces it; 0 turns it off.
            (let ((old kokoro--sleep-timer))
              (kokoro-sleep-timer 5)
              (should-not (memq old timer-list))
              (should (= (kokoro--sleep-timer-minutes) 5)))
            (kokoro-sleep-timer 0)
            (should-not kokoro--sleep-timer)
            (should-not (string-match-p "Stops in" (kokoro--header-line)))
            (should (string-match-p "\\[Sleep timer\\]" (kokoro--header-line)))
            ;; When it runs out, reading stops.
            (kokoro-sleep-timer 5)
            (setq sent nil)
            (funcall (timer--function kokoro--sleep-timer))
            (should-not kokoro--session)
            (should-not kokoro--ui-buffer)
            (should-not kokoro--sleep-timer)
            (should (equal (plist-get (car sent) :cmd) "stop")))
        (when kokoro--sleep-timer
          (cancel-timer kokoro--sleep-timer))))))

(ert-deftest kokoro-test-skipped-part-is-announced ()
  (kokoro-test--with-fake-server
    (with-temp-buffer
      (insert "Intro.\n#+begin_src elisp\n(car x)\n#+end_src\nOutro.\n")
      (org-mode)
      (let ((kokoro-lookahead 5))
        (kokoro-read-buffer))
      (should (equal (kokoro-test--spoken sent) '("Intro." "Code block." "Outro."))))))

(ert-deftest kokoro-test-read-from-point-starts-at-sentence ()
  (kokoro-test--with-fake-server
    (with-temp-buffer
      (insert "Alpha beta. Gamma delta epsilon. Zeta.")
      (goto-char (point-min))
      (search-forward "delta")
      (kokoro-read-from-point)
      (should (equal (car (kokoro-test--spoken sent)) "Gamma delta epsilon.")))))

(ert-deftest kokoro-test-continues-to-next-part ()
  (kokoro-test--with-fake-server
    (let ((parts 0))
      (with-temp-buffer
        (insert "Only sentence.")
        (kokoro--read (point-min) (point-max)
                      (list :next (lambda () (cl-incf parts) nil)))
        (kokoro-test--finish-all)
        (should (= parts 1))
        (should-not kokoro--session)))))

;;;; Voice and speed

(ert-deftest kokoro-test-buffer-local-voice ()
  (kokoro-test--with-fake-server
    (let ((kokoro-voice "af_heart")
          (kokoro-speed 1.0))
      (with-temp-buffer
        (insert "One. Two. Three.")
        (kokoro-read-buffer)
        (kokoro-test--play (car (car kokoro--pending)))
        (setq sent nil)
        (kokoro-select-voice "bm_george" t)
        ;; Only this buffer changed, and the sentence is read again with it.
        (should (equal kokoro-voice "bm_george"))
        (should (equal (default-value 'kokoro-voice) "af_heart"))
        (should (equal (plist-get (car (kokoro-test--speaks sent)) :voice) "bm_george"))
        (should (equal (plist-get (car (kokoro-test--speaks sent)) :text) "One."))
        ;; Speed changes keep to the buffer that has its own value.
        (setq-local kokoro-speed 1.2)
        (kokoro-faster)
        (should (= kokoro-speed 1.3))
        (should (= (default-value 'kokoro-speed) 1.0))
        (kokoro-set-speed 9)
        (should (= kokoro-speed 2.0))))))

(defmacro kokoro-test--with-sources (&rest body)
  "Run BODY with an empty sources file, bound to `sources-file'."
  (declare (indent 0))
  `(let* ((sources-file (make-temp-file "kokoro-sources-" nil ".eld"))
          (kokoro-sources-file sources-file)
          (kokoro--sources 'unread)
          (kokoro-voice "af_heart")
          (kokoro-speed 1.0)
          (book (make-temp-file "kokoro-book-" nil ".txt" "One. Two. Three.")))
     (delete-file sources-file)
     (unwind-protect (progn ,@body)
       (dolist (f (list sources-file book))
         (when (file-exists-p f) (delete-file f))))))

(ert-deftest kokoro-test-sources-remembered ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      ;; Choose a voice and speed for the file...
      (with-current-buffer (find-file-noselect book)
        (kokoro-read-buffer)
        (kokoro-select-voice "bm_george" t)
        (kokoro-set-speed 0.8 t)
        (kokoro-stop)
        (kill-buffer))
      (should (file-exists-p sources-file))
      ;; ...and they come back, also after Emacs forgets everything.
      (setq kokoro--sources 'unread)
      (with-current-buffer (find-file-noselect book)
        (should (equal kokoro-voice "af_heart")) ; not before reading
        (setq sent nil)
        (kokoro-read-buffer)
        (should (equal kokoro-voice "bm_george"))
        (should (= kokoro-speed 0.8))
        (should (equal (plist-get (car (kokoro-test--speaks sent)) :voice) "bm_george"))
        (should (= (plist-get (car (kokoro-test--speaks sent)) :speed) 0.8))
        ;; The usual voice is untouched.
        (should (equal (default-value 'kokoro-voice) "af_heart"))
        ;; Forgetting goes back to it, in the buffer and in the file.
        (kokoro-forget-source)
        (should (equal kokoro-voice "af_heart"))
        (kokoro-stop)
        (kill-buffer))
      (setq kokoro--sources 'unread)
      (should-not (kokoro--sources)))))

(ert-deftest kokoro-test-skip-text-per-file ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (with-temp-file book
        (insert "Emmaus,{1.42} situated near Jerusalem [3]. They talked."))
      (let ((kokoro-remove-regexps '("\\[[0-9]+\\]")))  ; for every file
        (with-current-buffer (find-file-noselect book)
          (kokoro-skip-text "{[0-9.]+}")
          (setq sent nil)
          (let ((kokoro-lookahead 5)) (kokoro-read-buffer))
          (should (equal (kokoro-test--spoken sent)
                         '("Emmaus, situated near Jerusalem ." "They talked.")))
          (kokoro-stop)
          (kill-buffer))
        ;; Remembered for the file, and only for it.
        (setq kokoro--sources 'unread)
        (with-current-buffer (find-file-noselect book)
          (setq sent nil)
          (kokoro-read-buffer)
          (should (equal (car (kokoro-test--spoken sent)) "Emmaus, situated near Jerusalem ."))
          ;; Reading it again starts over at the sentence playing.
          (kokoro-test--play (car (car kokoro--pending)))
          (setq sent nil)
          (kokoro-unskip-text "{[0-9.]+}")
          (should (equal (car (kokoro-test--spoken sent))
                         "Emmaus,{1.42} situated near Jerusalem ."))
          (kokoro-stop)
          (kill-buffer))
        (with-temp-buffer
          (insert "Other {2.1} text.")
          (setq sent nil)
          (kokoro-read-buffer)
          (should (equal (kokoro-test--spoken sent) '("Other {2.1} text.")))
          (kokoro-stop))))))

(ert-deftest kokoro-test-skip-text-checks-regexp ()
  (should-error (kokoro--check-regexp "[0-9") :type 'user-error)
  (should-error (kokoro--check-regexp "x*") :type 'user-error)
  (should-not (kokoro--check-regexp "{[0-9.]+}")))

(ert-deftest kokoro-test-sources-not-for-plain-buffers ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (with-temp-buffer
        (insert "No file.")
        (kokoro-read-buffer)
        (kokoro-select-voice "bf_emma" t)
        (should (equal kokoro-voice "bf_emma"))
        (kokoro-stop))
      (should-not (file-exists-p sources-file)))))

;;;; Resuming

(ert-deftest kokoro-test-resume-text-file ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (with-current-buffer (find-file-noselect book)
        (kokoro-read-buffer)
        (kokoro-test--play (car (car kokoro--pending)))
        (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))
        (kokoro-test--play (car (car kokoro--pending))) ; "Two."
        (kokoro-stop)
        (kill-buffer))
      ;; Written when reading stopped, and found after a restart.
      (setq kokoro--sources 'unread)
      (with-current-buffer (find-file-noselect book)
        (setq sent nil)
        (kokoro-resume)
        (should (equal (kokoro-test--spoken sent) '("Two." "Three.")))
        (kokoro-stop)
        (kill-buffer))
      ;; Elsewhere it asks which file, and opens it there.
      (with-temp-buffer
        (setq sent nil)
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt table &rest _)
                     (car (all-completions "" table)))))
          (kokoro-resume))
        (should (equal (buffer-file-name) (expand-file-name book)))
        (should (equal (car (kokoro-test--spoken sent)) "Two."))
        (kokoro-stop)
        (kill-buffer (find-buffer-visiting book))))))

(ert-deftest kokoro-test-resume-not-remembered ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      ;; Plain buffers, and kokoro-remember-place nil, keep no place.
      (with-temp-buffer
        (insert "One. Two.")
        (kokoro-read-buffer)
        (kokoro-test--play (car (car kokoro--pending)))
        (kokoro-stop))
      (let ((kokoro-remember-place nil))
        (with-current-buffer (find-file-noselect book)
          (kokoro-read-buffer)
          (kokoro-test--play (car (car kokoro--pending)))
          (kokoro-stop)
          (kill-buffer)))
      (should-not (kokoro--sources))
      (should-error (kokoro-resume) :type 'user-error))))

(ert-deftest kokoro-test-resume-epub-uses-nov-file-name ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (let ((chapters ["Chapter one. Ends here." "Chapter two. Middle part. Last part."])
            (gone-to nil))
        (with-temp-buffer
          ;; Imitate nov: no buffer-file-name, the EPUB in nov-file-name.
          (setq-local nov-file-name book)
          (setq-local nov-documents (vector 'a 'b))
          (setq-local nov-documents-index 1)
          (insert (aref chapters 1))
          (cl-letf (((symbol-function 'derived-mode-p)
                     (lambda (&rest modes) (memq 'nov-mode modes)))
                    ((symbol-function 'nov-goto-document)
                     (lambda (i)
                       (setq gone-to i nov-documents-index i)
                       (erase-buffer)
                       (insert (aref chapters i)))))
            (kokoro-read-buffer)
            (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))
            (kokoro-test--play (car (car kokoro--pending))) ; "Middle part."
            (kokoro-stop)
            (should (equal (plist-get (plist-get (cdr (assoc (abbreviate-file-name book)
                                                              (kokoro--sources)))
                                                  :place)
                                      :chapter)
                           1))
            ;; Reopened at another chapter: it goes back to chapter two.
            (nov-goto-document 0)
            (setq sent nil)
            (kokoro-resume)
            (should (= gone-to 1))
            (should (equal (car (kokoro-test--spoken sent)) "Middle part."))
            (kokoro-stop)))))))

(ert-deftest kokoro-test-resume-pdf-page ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (let ((pages '((1 . "Page one.") (2 . "Start of two. Then more. End.")))
            (shown nil))
        (cl-letf (((symbol-function 'pdf-info-number-of-pages) (lambda () 2))
                  ((symbol-function 'pdf-view-goto-page) (lambda (p &rest _) (setq shown p)))
                  ((symbol-function 'pdf-info-charlayout)
                   (lambda (page)
                     (mapcar (lambda (c) (list c '(0.1 0.5 0.2 0.52))) (alist-get page pages)))))
          (with-current-buffer (find-file-noselect book)
            (cl-letf (((symbol-function 'derived-mode-p)
                       (lambda (&rest modes) (memq 'pdf-view-mode modes))))
              (kokoro--read-pdf-page (current-buffer) 2)
              (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))
              (kokoro-test--play (car (car kokoro--pending))) ; "Then more."
              (kokoro-stop)
              (setq kokoro--sources 'unread)
              (setq sent nil)
              (kokoro-resume)
              (should (= shown 2))
              (should (equal (kokoro-test--spoken sent) '("Then more." "End.")))
              ;; Going on from the resumed place notes the right offset.
              (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))
              (kokoro-test--play (car (car kokoro--pending))) ; "End."
              (kokoro-stop)
              (setq sent nil)
              (kokoro-resume)
              (should (equal (kokoro-test--spoken sent) '("End.")))
              (kokoro-stop))
            (kill-buffer)))))))

;;;; pdf-canvas (real, when it is on the load path and its module loads)

(defun kokoro-test--canvas-p ()
  "Non-nil when pdf-canvas and its module can be used."
  (and (require 'pdf-canvas nil t)
       (ignore-errors (pdf-canvas--load-module) t)
       (fboundp 'pdf-canvas-char-layout)))

(ert-deftest kokoro-test-pdf-canvas ()
  (skip-unless (kokoro-test--canvas-p))
  (kokoro-test--with-fake-server
    (let* ((file (expand-file-name "test.pdf" (file-name-directory
                                               (locate-library "pdf-canvas"))))
           (pdf-canvas-prefetch nil)
           (pdf (progn (skip-unless (file-exists-p file))
                       (pdf-canvas-open file)))
           (marks 'unset))
      (unwind-protect
          (with-current-buffer pdf
            (should (kokoro--pdf-p))
            (should (= (kokoro--pdf-page-count pdf) 3))
            (cl-letf* ((set-marks (symbol-function 'pdf-canvas-set-marks))
                       ((symbol-function 'pdf-canvas-set-marks)
                        (lambda (m &optional color)
                          (setq marks m)
                          (funcall set-marks m color))))
              ;; Page 1 is read from its first sentence.
              (kokoro-read-dwim)
              (should (equal (car (kokoro-test--spoken sent))
                             "The quick brown fox jumps over the lazy dog."))
              (kokoro-test--play (car (car kokoro--pending)))
              ;; The sentence is tinted on page 1, line by line.
              (should (consp marks))
              (should (= (car (car marks)) 1))
              ;; At the end of the page, reading goes on to page 2.
              (setq sent nil)
              (funcall (plist-get kokoro--session :next))
              (should (= (plist-get kokoro--session :page) 2))
              (should (= (pdf-canvas-current-page) 2))
              ;; Page 1 ends mid-sentence, so the first sentence of
              ;; page 2 was read with it.
              (should (equal (car (kokoro-test--spoken sent))
                             "Section 1.1 starts here."))
              (kokoro-stop)
              ;; Stopping takes the tint away.
              (should (null marks))
              ;; C-c t r reads just the selection.
              (pdf-canvas-add-selection '(:page 3 :ends (0 0 1 1) :mode 2))
              (setq sent nil)
              (call-interactively #'kokoro-read-region)
              (should (string-match-p "Page three"
                                      (string-join (kokoro-test--spoken sent) " ")))
              (kokoro-stop)))
        (kill-buffer pdf)))))

(ert-deftest kokoro-test-pdf-canvas-read-on-from-selection ()
  (skip-unless (kokoro-test--canvas-p))
  (kokoro-test--with-fake-server
    (let* ((file (expand-file-name "test.pdf" (file-name-directory
                                               (locate-library "pdf-canvas"))))
           (pdf-canvas-prefetch nil)
           (pdf (progn (skip-unless (file-exists-p file))
                       (pdf-canvas-open file))))
      (unwind-protect
          (with-current-buffer pdf
            ;; "starts here." selected on page 2, dragged either way:
            ;; reading begins at its sentence, not at the top of the page.
            (dolist (ends '((0.25 0.488 0.35 0.488) (0.35 0.488 0.25 0.488)))
              (pdf-canvas-add-selection (list :page 2 :ends ends :mode 0))
              (setq sent nil)
              (kokoro-read-dwim)
              (should (equal (car (kokoro-test--spoken sent)) "Section 1.1 starts here."))
              (should (= (plist-get kokoro--session :page) 2))
              (should (= (pdf-canvas-current-page) 2))
              (kokoro-stop)
              (pdf-canvas-remove-selection 0))
            ;; A click on page 2's first line, without a selection.
            (cl-letf (((symbol-function 'pdf-canvas-posn-place)
                       (lambda (_posn) '(2 0.2 0.08))))
              (setq sent nil)
              (kokoro-read-from-here '(mouse-1 nil))
              (should (equal (kokoro-test--spoken sent)
                             '("Page two of the test file." "Section 1.1 starts here.")))
              (kokoro-stop)))
        (kill-buffer pdf)))))

(ert-deftest kokoro-test-pdf-offset-goes-on-to-next-page ()
  (kokoro-test--with-fake-server
    ;; Two columns: the right one is read after the whole left one.
    (let ((pages '((1 . (("Left one. Left two." 0.1 0.2) ("Right one. Right two." 0.6 0.1)))
                   (2 . (("Next page." 0.1 0.2)))))
          (pdf (generate-new-buffer "pdf")))
      (cl-letf (((symbol-function 'pdf-info-number-of-pages) (lambda () 2))
                ((symbol-function 'pdf-view-goto-page) #'ignore)
                ((symbol-function 'pdf-info-charlayout)
                 (lambda (page)
                   (apply #'append
                          (mapcar (pcase-lambda (`(,text ,x ,y))
                                    (append (mapcar (lambda (c) (list c (list x y (+ x 0.3) (+ y 0.02))))
                                                    text)
                                            (list (list ?\n (list x y x (+ y 0.02))))))
                                  (alist-get page pages)))))
                ((symbol-function 'derived-mode-p)
                 (lambda (&rest modes) (memq 'pdf-view-mode modes))))
        (unwind-protect
            (with-current-buffer pdf
              ;; Near the top of the right column, above the left one's text.
              (let ((offset (kokoro--pdf-offset pdf 1 0.7 0.11)))
                (should (= offset (length "Left one. Left two.\n")))
                (kokoro--read-pdf-page pdf 1 offset))
              (should (equal (kokoro-test--spoken sent) '("Right one." "Right two.")))
              (kokoro-test--finish-all)
              (should (equal (kokoro-test--spoken sent)
                             '("Right one." "Right two." "Next page.")))
              (kokoro-stop)
              ;; A pdf-tools selection in the right column: read on from it.
              (cl-letf (((symbol-function 'pdf-view-active-region-p) #'always)
                        ((symbol-function 'pdf-view-active-region)
                         (lambda (&rest _) '(1 (0.65 0.1 0.9 0.12)))))
                (setq sent nil)
                (kokoro-read-dwim)
                (should (equal (kokoro-test--spoken sent) '("Right one." "Right two.")))
                (kokoro-stop)))
          (kill-buffer pdf))))))

;;;; Moving about

(ert-deftest kokoro-test-repeat-and-paragraphs ()
  (kokoro-test--with-fake-server
    (with-temp-buffer
      (insert "One a. One b.\n\nTwo a. Two b.\n\nThree a.")
      (kokoro-read-buffer)
      (kokoro-test--play (car (car kokoro--pending)))           ; One a.
      (setq sent nil)
      (kokoro-repeat)
      (should (equal (car (kokoro-test--spoken sent)) "One a."))
      (kokoro-test--play (car (car kokoro--pending)))
      (setq sent nil)
      (kokoro-next-paragraph)
      (should (equal (car (kokoro-test--spoken sent)) "Two a."))
      (kokoro--handle (list :event "end" :id (car (car kokoro--pending))))
      (kokoro-test--play (car (car kokoro--pending)))           ; Two b.
      ;; Back to the start of this paragraph, then to the one before.
      (setq sent nil)
      (kokoro-previous-paragraph)
      (should (equal (car (kokoro-test--spoken sent)) "Two a."))
      (kokoro-test--play (car (car kokoro--pending)))
      (setq sent nil)
      (kokoro-previous-paragraph)
      (should (equal (car (kokoro-test--spoken sent)) "One a."))
      ;; From the last paragraph, skipping on ends the reading.
      (kokoro-stop)
      (goto-char (point-max))
      (kokoro-read-paragraph)
      (kokoro-test--play (car (car kokoro--pending)))
      (kokoro-next-paragraph)
      (should-not kokoro--session))
    (should-error (kokoro-repeat) :type 'user-error)))

(ert-deftest kokoro-test-pdf-back-and-forth-across-pages ()
  (kokoro-test--with-fake-server
    (let ((pages '((1 . "First page. Its end.") (2 . "Second page. More here.")))
          (pdf (generate-new-buffer "pdf")))
      (cl-letf (((symbol-function 'pdf-info-number-of-pages) (lambda () 2))
                ((symbol-function 'pdf-info-charlayout)
                 (lambda (page)
                   (mapcar (lambda (c) (list c '(0.1 0.5 0.2 0.52))) (alist-get page pages)))))
        (unwind-protect
            (progn
              (kokoro--read-pdf-page pdf 2)
              (kokoro-test--play (car (car kokoro--pending)))   ; Second page.
              ;; Previous at the top of a page: last sentence of the one before.
              (setq sent nil)
              (kokoro-previous)
              (should (= (plist-get kokoro--session :page) 1))
              (should (equal (kokoro-test--spoken sent) '("Its end.")))
              (kokoro-test--play (car (car kokoro--pending)))
              ;; ] turns the page; [ at its top goes to the start of the one before.
              (setq sent nil)
              (kokoro-next-paragraph)
              (should (= (plist-get kokoro--session :page) 2))
              (kokoro-test--play (car (car kokoro--pending)))
              (setq sent nil)
              (kokoro-previous-paragraph)
              (should (= (plist-get kokoro--session :page) 1))
              (should (equal (car (kokoro-test--spoken sent)) "First page."))
              ;; On page 1 there is nothing before: previous stays on it.
              (kokoro-test--play (car (car kokoro--pending)))
              (kokoro-previous)
              (should (= (plist-get kokoro--session :page) 1)))
          (kokoro-stop)
          (kill-buffer pdf))))))

(ert-deftest kokoro-test-epub-previous-chapter ()
  (kokoro-test--with-fake-server
    (let ((chapters ["One first. One last." "Two first. Two last."]))
      (with-temp-buffer
        (setq-local nov-documents (vector 'a 'b))
        (setq-local nov-documents-index 1)
        (insert (aref chapters 1))
        (cl-letf (((symbol-function 'derived-mode-p)
                   (lambda (&rest modes) (memq 'nov-mode modes)))
                  ((symbol-function 'nov-previous-document)
                   (lambda ()
                     (setq nov-documents-index (1- nov-documents-index))
                     (erase-buffer)
                     (insert (aref chapters nov-documents-index)))))
          (kokoro-read-buffer)
          (kokoro-test--play (car (car kokoro--pending)))
          (setq sent nil)
          (kokoro-previous)
          (should (= nov-documents-index 0))
          (should (equal (kokoro-test--spoken sent) '("One last.")))
          ;; Chapter one has none before it.
          (should-not (plist-get kokoro--session :prev))
          (kokoro-stop))))))

;;;; Saving audio

(defmacro kokoro-test--capturing-narration (&rest body)
  "Run BODY with the narrate script replaced; `narrated' holds (ARGS TEXT VOICE SPEED)."
  (declare (indent 0))
  `(let (narrated)
     (cl-letf (((symbol-function 'kokoro--narrate)
                (lambda (args _output voice speed &optional _delete)
                  (push (list args
                              (and (equal (car args) "--lines")
                                   (with-temp-buffer
                                     (insert-file-contents (cadr args))
                                     (buffer-string)))
                              voice speed)
                        narrated)
                  (when (equal (car args) "--lines")
                    (delete-file (cadr args))))))
       ,@body)))

(ert-deftest kokoro-test-export-is-cleaned-like-reading ()
  (kokoro-test--capturing-narration
    (kokoro-test--with-sources
      (let ((org (make-temp-file "kokoro-notes-" nil ".org"
                                 (concat "Give 5 mg daily. Ref {1.2} here.\n\n"
                                         "#+begin_src elisp\n(x)\n#+end_src\n"
                                         "After ≥ 2 doses.\n"))))
        (unwind-protect
            (progn
              (with-current-buffer (find-file-noselect org)
                (kokoro-skip-text "{[0-9.]+}")
                (kokoro-select-voice "bm_george" t)
                (kill-buffer))
              (kokoro-save-audio org "/tmp/out.mp3")
              (pcase-let ((`(,args ,text ,voice ,speed) (car narrated)))
                (should (equal (car args) "--lines"))
                (should (equal text (concat "Give 5 milligrams daily.\nRef here.\n\n"
                                            "Code block.\nAfter greater than or equal to 2 doses.")))
                (should (equal voice "bm_george"))
                (should (= speed 1.0)))
              ;; The file it opened is closed again.
              (should-not (find-buffer-visiting org)))
          (delete-file org))))))

(ert-deftest kokoro-test-export-region-and-word ()
  (kokoro-test--capturing-narration
    (with-temp-buffer
      (insert "Skip this. Read this one. And this.")
      (goto-char (point-min))
      (search-forward "Read")
      (kokoro-save-region-audio (match-beginning 0) (point-max) "/tmp/r.wav")
      (should (equal (nth 1 (car narrated)) "Read this one.\nAnd this.")))
    ;; Word files go to the script as they are.
    (kokoro-save-audio "/tmp/report.docx" "/tmp/report.mp3")
    (should (equal (car (car narrated)) '("/tmp/report.docx")))))

(ert-deftest kokoro-test-narration-progress ()
  (let ((kokoro--narrations (list (list 'proc "book.mp3" 41 100))))
    (should (equal (kokoro--narrations-mode-line) " Narrating book.mp3 41%")))
  (should (equal (kokoro--audio-name "notes.org")
                 (concat "notes." kokoro-audio-format))))

;;;; Voice description

(ert-deftest kokoro-test-model-directory ()
  (let ((process-environment '("HOME=/home/me")))
    (let ((kokoro-model-directory nil))
      (should (equal (kokoro--process-environment "A=1")
                     (list "A=1" (concat "SUPERTONIC_CACHE_DIR="
                                   (expand-file-name "~/.cache/supertonic3"))
                           "HOME=/home/me"))))
    (let ((kokoro-model-directory "/opt/kokoro"))
      (should (equal (kokoro--process-environment "A=1")
                     '("A=1" "HF_HUB_CACHE=/opt/kokoro"
                       "SUPERTONIC_CACHE_DIR=/opt/kokoro/supertonic3" "HOME=/home/me"))))
    (let ((process-environment '("SUPERTONIC_CACHE_DIR=/opt/st")))
      (should (member "SUPERTONIC_CACHE_DIR=/opt/st" (kokoro--process-environment))))))

;; A model directory laid out like the real one: Kokoro voices as links
;; to links to the data, as the Hugging Face cache keeps them.
(defun kokoro-test--fake-models (dir)
  (let ((snap (expand-file-name "models--hexgrad--Kokoro-82M/snapshots/abc/voices" dir))
        (refs (expand-file-name "models--hexgrad--Kokoro-82M/blobs" dir))
        (data (expand-file-name "blobs/fe" dir)))
    (dolist (d (list snap refs data (expand-file-name "supertonic3/onnx" dir)))
      (make-directory d t))
    (with-temp-file (expand-file-name "feb6" data) (insert (make-string 500 ?k)))
    (with-temp-file (expand-file-name "feb6.refs" data) (insert "x"))
    (make-symbolic-link "../../blobs/fe/feb6" (expand-file-name "0ab5" refs))
    (make-symbolic-link "../../../blobs/0ab5" (expand-file-name "af_heart.pt" snap))
    (dolist (f '("supertonic3/onnx/vocoder.onnx"))
      (with-temp-file (expand-file-name f dir) (insert (make-string 100 ?p))))))

(ert-deftest kokoro-test-downloaded-voices ()
  (let* ((dir (make-temp-file "kokoro-models" t))
         (kokoro-model-directory dir))
    (unwind-protect
        (progn
          (kokoro-test--fake-models dir)
          (should (equal (kokoro--downloaded-voices)
                         '("af_heart" "st-*")))
          (should (kokoro--voice-files "st-hu-F1"))
          (should-not (kokoro--voice-files "bm_george"))
          (should (= (kokoro--disk-size (kokoro--voice-files "af_heart")) 500))
          (should (= (kokoro--disk-size (kokoro--voice-files "st-*")) 100))
          (cl-letf (((symbol-function 'yes-or-no-p) #'always))
            (kokoro-delete-voice "af_heart")
            (kokoro-delete-voice "st-*"))
          (should-not (kokoro--downloaded-voices))
          ;; The data the links led to is gone too, not only the links.
          (should-not (directory-files (expand-file-name "blobs/fe" dir) nil "feb6"))
          (should-not (directory-files (expand-file-name "models--hexgrad--Kokoro-82M/blobs" dir)
                                       nil "0ab5"))
          (should-error (kokoro-delete-voice "af_heart") :type 'user-error))
      (delete-directory dir t))))

(ert-deftest kokoro-test-voice-description ()
  (should (equal (kokoro--voice-description "af_heart") "American English, female"))
  (should (equal (kokoro--voice-description "bm_george") "British English, male"))
  (should (equal (kokoro--voice-description "st-is-F1") "is, female (Supertonic)"))
  (should (equal (kokoro--voice-description "hf_alpha") "Hindi, female"))
  (should (equal (kokoro--voice-description "st-hu-F1") "Hungarian, female (Supertonic)"))
  (should (equal (kokoro--voice-description "st-en-M3") "English, male (Supertonic)"))
  (should (equal (kokoro--voice-description "st-vi-") "vi (Supertonic)"))
  (should (equal (kokoro--voice-description "xx") "Other")))

;;;; Header line

(ert-deftest kokoro-test-header-line ()
  (kokoro-test--with-fake-server
    (with-temp-buffer
      (setq-local header-line-format "Chapter title")
      (insert "One sentence. Another one.")
      (kokoro-read-buffer)
      (should kokoro-mode)
      ;; The controls take the place of the header line the buffer had.
      (should (equal header-line-format (list kokoro--header)))
      (kokoro-test--play (car (car kokoro--pending)))
      (let ((line (kokoro--header-line)))
        (should (string-match-p "\\[Pause\\]" line))
        (should (string-match-p "Voice: af_heart" line))
        ;; Progress comes last, escaped for the header line.
        (should (string-match-p "\\[Speed: 1\\.0\\] \\[Sleep timer\\]  0%%\\'" line))
        (should (get-text-property (string-search "[Stop]" line) 'local-map line)))
      (kokoro-pause)
      (should (string-match-p "\\[Resume\\]" (kokoro--header-line)))
      (kokoro-stop)
      (should-not kokoro-mode)
      (should (equal header-line-format "Chapter title")))))

;;;; PDF

(defun kokoro-test--pdf-text (lines page)
  "Insert LINES as PDF text of PAGE: line N sits at height N/10."
  (cl-loop for line in lines
           for n from 1
           do (cl-loop for ch across (concat line "\n")
                       for x from 0
                       do (insert (propertize (char-to-string ch) 'kokoro-pdf
                                              (list page (* x 0.01) (* n 0.1)
                                                    (* (1+ x) 0.01) (+ (* n 0.1) 0.05)))))))

(ert-deftest kokoro-test-pdf-boxes ()
  (with-temp-buffer
    (kokoro-test--pdf-text '("Abc def" "ghi.") 4)
    ;; One box per line, around the characters that are not spaces.
    (should (equal (kokoro-test--round (kokoro--pdf-boxes (point-min) (point-max)))
                   '((4 (0.0 0.1 0.07 0.15) (0.0 0.2 0.04 0.25)))))
    ;; Part of a line.
    (should (equal (kokoro-test--round (kokoro--pdf-boxes 5 8)) '((4 (0.04 0.1 0.07 0.15)))))))

(defun kokoro-test--round (boxes)
  (mapcar (lambda (page)
            (cons (car page)
                  (mapcar (lambda (box) (mapcar (lambda (x) (/ (fround (* x 100)) 100)) box))
                          (cdr page))))
          boxes))

(ert-deftest kokoro-test-pdf-highlight-has-no-outline ()
  (let ((kokoro-pdf-highlight-color "#ffd84d")
        (kokoro-pdf-highlight-opacity 0.25)
        marker underline)
    (cl-letf (((symbol-function 'pdf-view-image-size) (lambda (&rest _) '(800 . 1000)))
              ((symbol-function 'pdf-view-create-image) (lambda (data &rest _) data))
              ((symbol-function 'pdf-view-display-image) #'ignore)
              ((symbol-function 'pdf-info-renderpage-text-regions)
               (lambda (_page _width single _style _file &rest regions)
                 (setq marker (cons single regions))))
              ((symbol-function 'pdf-info-renderpage-highlight)
               (lambda (_page _width _file &rest regions) (setq underline regions))))
      ;; The marker is drawn like a selection: the words in black on the
      ;; pale color the highlight has on white paper, with no box around.
      (let ((kokoro-pdf-highlight-style 'marker))
        (kokoro--pdf-show-boxes 3 '((0.1 0.2 0.5 0.3)))
        (should (equal marker '(t ("black" "#fff5d2" (0.1 0.2 0.5 0.3)))))
        (should-not underline))
      ;; Underlines are a thin solid bar under each line, leaving the words clear.
      (let ((kokoro-pdf-highlight-style 'underline))
        (kokoro--pdf-show-boxes 3 '((0.1 0.2 0.5 0.3)))
        (pcase-let ((`((,fill ,edge ,opacity (,l ,top ,r ,bottom))) underline))
          (should (equal fill edge))
          (should (= opacity 1.0))
          (should (equal (list l r) '(0.1 0.5)))
          (should (= top 0.3))
          (should (< (abs (- bottom 0.31)) 1e-9)))))))

(ert-deftest kokoro-test-pdf-page-margins-and-numbers ()
  (let ((kokoro-pdf-margins '(0.1 . 0.1))
        (layout (lambda (_page)
                  ;; A header at the top, a page number at the bottom.
                  (append (mapcar (lambda (c) (list c '(0.1 0.02 0.2 0.04))) "Running header")
                          (list (list ?\n '(0.2 0.02 0.2 0.04)))
                          (mapcar (lambda (c) (list c '(0.1 0.5 0.2 0.52))) "Body text.")
                          (list (list ?\n '(0.2 0.5 0.2 0.52)))
                          (mapcar (lambda (c) (list c '(0.5 0.85 0.6 0.87))) "12")))))
    (cl-letf (((symbol-function 'pdf-info-charlayout) layout))
      (with-temp-buffer
        (kokoro--pdf-insert-page (current-buffer) 1)
        (should (equal (string-trim (buffer-string)) "Body text."))
        (goto-char (point-min))
        (search-forward "B")
        (should (equal (get-text-property (1- (point)) 'kokoro-pdf) '(1 0.1 0.5 0.2 0.52)))))))

(ert-deftest kokoro-test-pdf-margins-per-file ()
  (kokoro-test--with-fake-server
    (kokoro-test--with-sources
      (let ((kokoro-pdf-margins '(0.06 . 0.06))
            (other (make-temp-file "kokoro-other-" nil ".pdf")))
        (cl-letf (((symbol-function 'pdf-info-number-of-pages) (lambda () 1))
                  ((symbol-function 'pdf-info-charlayout)
                   (lambda (_page)
                     ;; "Header." at 10% of the height, "Body." at 50%.
                     (append (mapcar (lambda (c) (list c '(0.1 0.10 0.2 0.12))) "Header. ")
                             (mapcar (lambda (c) (list c '(0.1 0.50 0.2 0.52))) "Body.")))))
          (unwind-protect
              (progn
                ;; With the usual margins the header is read.
                (with-current-buffer (find-file-noselect book)
                  (setq sent nil)
                  (kokoro--read-pdf-page (current-buffer) 1)
                  (should (equal (kokoro-test--spoken sent) '("Header." "Body.")))
                  ;; This PDF leaves out its top 15%.
                  (kokoro-set-pdf-margins 15 5)
                  (should (equal kokoro-pdf-margins '(0.15 . 0.05)))
                  (kokoro-stop)
                  (kill-buffer))
                ;; Remembered: a new buffer of it, after a restart, leaves it out.
                (setq kokoro--sources 'unread)
                (with-current-buffer (find-file-noselect book)
                  (setq sent nil)
                  (kokoro--read-pdf-page (current-buffer) 1)
                  (should (equal (kokoro-test--spoken sent) '("Body.")))
                  (kokoro-stop)
                  (kill-buffer))
                ;; Other PDFs keep the usual margins.
                (with-current-buffer (find-file-noselect other)
                  (setq sent nil)
                  (kokoro--read-pdf-page (current-buffer) 1)
                  (should (equal (kokoro-test--spoken sent) '("Header." "Body.")))
                  (kokoro-stop)
                  (kill-buffer)))
            (delete-file other)))
        (should-error (kokoro-set-pdf-margins 60 50) :type 'user-error)))))

(ert-deftest kokoro-test-hyphenated-over-lines ()
  ;; "Liber-" at the end of a line and "ation" on the next: one word.
  (dolist (text (list "The Liber-\nation of oxygen."
                      "The Liber- \n   ation of oxygen."     ; spaces around the break
                      "The Liber­\nation of oxygen."    ; soft hyphen, as in PDFs
                      "The Liber‐\nation of oxygen."))  ; Unicode hyphen
    (should (equal (kokoro-test--sentences text) (list text)))
    (should (equal (kokoro--text text) "The Liberation of oxygen.")))
  (should (equal (kokoro--text "Liber­ation") "Liberation"))
  ;; Hyphens within a line, and numbers, stay.
  (should (equal (kokoro--text "A well-known one-\nliner") "A well-known oneliner"))
  ;; A ¬ joins the word even within a line.
  (should (equal (kokoro--text "The inflam¬ mation and liber¬\nation.")
                 "The inflammation and liberation."))
  ;; A long sentence is not cut between the halves.
  (let* ((kokoro-max-chars 40)
         (parts (kokoro-test--sentences
                 (concat (mapconcat #'identity (make-list 6 "word") " ") " liber-\nation "
                         (mapconcat #'identity (make-list 6 "word") " ")))))
    (should-not (cl-some (lambda (p) (string-match-p "-\\'" (string-trim p))) parts))))

(ert-deftest kokoro-test-pdf-sentence-carried-over ()
  (kokoro-test--with-fake-server
    (let ((pages '((1 . "First page starts. It runs on-") (2 . "to the next page. Second page.")))
          (pdf (generate-new-buffer "pdf")))
      (cl-letf (((symbol-function 'pdf-info-number-of-pages) (lambda () 2))
                ((symbol-function 'pdf-info-charlayout)
                 (lambda (page)
                   (mapcar (lambda (c) (list c '(0.1 0.5 0.2 0.52))) (alist-get page pages)))))
        (unwind-protect
            (let ((kokoro-lookahead 5))
              (kokoro--read-pdf-page pdf 1)
              (should (equal (kokoro-test--spoken sent)
                             '("First page starts." "It runs onto the next page.")))
              (should (equal (funcall (plist-get kokoro--session :progress)) "page 1/2"))
              (setq sent nil)
              ;; Finishing page 1 turns to page 2, which starts after the
              ;; part already read.
              (dolist (e kokoro--pending)
                (kokoro--handle (list :event "end" :id (car e))))
              (should (equal (kokoro-test--spoken sent) '("Second page.")))
              (should (equal (funcall (plist-get kokoro--session :progress)) "page 2/2")))
          (kill-buffer pdf))))))

;;; kokoro-test.el ends here
