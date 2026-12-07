import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/constants/app_colors.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../data/models/master_category_model.dart';
import '../../data/models/operator_pin_model.dart';
import '../../data/services/inventory_service.dart';
import '../inventory/widgets/master_categories_manage_dialog.dart';

class AdminPanelScreen extends StatefulWidget {
  const AdminPanelScreen({super.key});

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  final Set<String> _selectedMasterCategories = {'eletronica'};

  bool _isCreating = false;
  String? _errorMessage;

  void _toggleSectorSelection(Set<String> targetSet, String sectorId, bool selected) {
    final lower = sectorId.trim().toLowerCase();
    if (lower == 'todas') {
      if (selected) {
        targetSet
          ..clear()
          ..add('todas');
      }
      return;
    }

    if (selected) {
      targetSet.remove('todas');
      targetSet.add(lower);
    } else {
      if (targetSet.length > 1) {
        targetSet.remove(lower);
      }
    }
  }

  Widget _buildSectorSelector({
    required Set<String> selectedSectors,
    required List<MasterCategoryModel> masterCats,
    required bool isMobile,
    required void Function(String sectorId, bool selected) onToggle,
  }) {
    final isMasterSelected = selectedSectors.contains('todas');
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilterChip(
          avatar: Icon(
            Icons.stars,
            size: 16,
            color: isMasterSelected ? const Color(0xFF7C3AED) : AppColors.textSecondary,
          ),
          label: Text(
            isMobile ? 'Mestre (Todos)' : 'Mestre (Acesso a Todos os Setores)',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: isMasterSelected ? FontWeight.w700 : FontWeight.w500,
              color: isMasterSelected ? const Color(0xFF7C3AED) : AppColors.textPrimary,
            ),
          ),
          selected: isMasterSelected,
          selectedColor: const Color(0xFFEDE9FE),
          checkmarkColor: const Color(0xFF7C3AED),
          onSelected: (val) => onToggle('todas', val),
        ),
        ...masterCats.map((mc) {
          final lowerId = mc.id.toLowerCase();
          final isSelected = !isMasterSelected && selectedSectors.contains(lowerId);
          return FilterChip(
            avatar: Icon(
              mc.icon,
              size: 16,
              color: isSelected ? mc.color : AppColors.textSecondary,
            ),
            label: Text(
              mc.name,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? mc.color : AppColors.textPrimary,
              ),
            ),
            selected: isSelected,
            selectedColor: mc.color.withValues(alpha: 0.15),
            checkmarkColor: mc.color,
            onSelected: (val) => onToggle(lowerId, val),
          );
        }),
      ],
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _handleCreatePin() async {
    if (!InventoryService.instance.isAdminUser) {
      setState(() => _errorMessage = 'Acesso negado: Apenas tomibr20@gmail.com pode criar PINs.');
      return;
    }

    final name = _nameController.text.trim();
    final pin = _pinController.text.trim();

    if (name.isEmpty) {
      setState(() => _errorMessage = 'Informe o nome do operador ou setor.');
      return;
    }
    if (pin.length != 4 || int.tryParse(pin) == null) {
      setState(() => _errorMessage = 'O PIN deve conter exatamente 4 dígitos numéricos.');
      return;
    }
    if (_selectedMasterCategories.isEmpty) {
      setState(() => _errorMessage = 'Selecione pelo menos um setor autorizado ou o perfil Mestre.');
      return;
    }

    setState(() {
      _isCreating = true;
      _errorMessage = null;
    });

    try {
      await InventoryService.instance.createOperatorPin(
        name: name,
        pin: pin,
        masterCategories: _selectedMasterCategories.toList(),
      );
      _nameController.clear();
      _pinController.clear();
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'PIN para "$name" cadastrado com sucesso!',
        );
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString().replaceAll('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _isCreating = false);
      }
    }
  }

  Future<void> _openEditPinDialog(OperatorPinModel pinModel) async {
    if (!InventoryService.instance.isAdminUser) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockZero,
        message: 'Acesso negado: Apenas tomibr20@gmail.com pode editar funcionários e PINs.',
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final editNameCtrl = TextEditingController(text: pinModel.name);
    final editPinCtrl = TextEditingController(text: pinModel.pin);
    final Set<String> editSectors = pinModel.masterCategories.toSet();
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final masterCats = InventoryService.instance.masterCategories;
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.edit_outlined, color: AppColors.primary, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Editar Funcionário / PIN',
                    style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (dialogError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: AppColors.stockZero.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          dialogError!,
                          style: GoogleFonts.inter(fontSize: 12, color: AppColors.stockZero),
                        ),
                      ),
                    ],
                    TextField(
                      controller: editNameCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Nome do Funcionário / Operador *',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: editPinCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 4,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'PIN (4 dígitos) *',
                        counterText: '',
                        prefixIcon: Icon(Icons.pin_outlined),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Setores Autorizados (marque um ou mais, ou Mestre):',
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    _buildSectorSelector(
                      selectedSectors: editSectors,
                      masterCats: masterCats,
                      isMobile: MediaQuery.of(context).size.width < 600,
                      onToggle: (sectorId, selected) {
                        setDialogState(() {
                          _toggleSectorSelection(editSectors, sectorId, selected);
                        });
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              ElevatedButton.icon(
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Salvar Alterações'),
                onPressed: () async {
                  try {
                    final updated = await InventoryService.instance.updateOperatorPin(
                      id: pinModel.id,
                      name: editNameCtrl.text,
                      pin: editPinCtrl.text,
                      masterCategories: editSectors.toList(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx);
                    AppSnackBar.showWithMessenger(
                      messenger,
                      backgroundColor: AppColors.stockNormal,
                      message: 'Funcionário "${updated.name}" atualizado com sucesso!',
                    );
                  } catch (e) {
                    setDialogState(() {
                      dialogError = e.toString().replaceAll('Exception: ', '');
                    });
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _handleDeletePin(OperatorPinModel pinModel) async {
    if (!InventoryService.instance.isAdminUser) {
      AppSnackBar.show(
        context,
        backgroundColor: AppColors.stockZero,
        message: 'Acesso negado: Apenas tomibr20@gmail.com pode revogar PINs.',
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remover Autorização?'),
        content: Text(
          'Deseja realmente revogar e excluir o PIN do operador "${pinModel.name}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.stockZero),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revogar PIN'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await InventoryService.instance.deleteOperatorPin(pinModel.id);
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockNormal,
          message: 'PIN de "${pinModel.name}" excluído.',
        );
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.show(
          context,
          backgroundColor: AppColors.stockZero,
          message: e.toString().replaceAll('Exception: ', ''),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = InventoryService.instance.isAdminUser;
    final currentEmail = InventoryService.instance.currentUserEmail;

    if (!isAdmin) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Acesso Restrito'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lock_person_outlined,
                      size: 58,
                      color: Color(0xFFDC2626),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Acesso Exclusivo ao Administrador',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'O Painel do Administrador e gerenciamento de PINs é restrito exclusivamente ao usuário tomibr20@gmail.com.\n\nSua sessão atual: ${currentEmail ?? "Não autenticado"}',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 28),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    ),
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Voltar ao Estoque'),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final isMobile = MediaQuery.of(context).size.width < 600;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.primaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Icon(Icons.admin_panel_settings, color: AppColors.primary, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isMobile ? 'Painel do Administrador' : 'Painel do Administrador (Gestão Geral)',
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(isMobile ? 14 : 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Badge de Usuário Administrador Autenticado
                Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.verified_user, color: Color(0xFF16A34A), size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Administrador & Arquiteto: Tomas Pereyra (tomibr20@gmail.com)',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF15803D),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Card de Introdução
                Container(
                  padding: EdgeInsets.all(isMobile ? 14 : 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.security, size: isMobile ? 28 : 36, color: AppColors.primary),
                      SizedBox(width: isMobile ? 12 : 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Gestão de PINs de Segurança para Retirada de Estoque',
                              style: GoogleFonts.inter(
                                fontSize: isMobile ? 15 : 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Cadastre os PINs de 4 dígitos que os operadores, técnicos e monitores de linha usarão para autorizar a baixa de componentes e placas no carrinho de separação.',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Card de Gestão de Categorias Mestres Industriais (Responsivo)
                Container(
                  padding: EdgeInsets.all(isMobile ? 14 : 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final stackVertically = constraints.maxWidth < 520;
                      final infoRow = Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.dashboard_customize_outlined,
                                color: AppColors.primary, size: 24),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Setores da Fábrica',
                                  style: GoogleFonts.inter(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Adicione, edite ou remova setores da fábrica (ex: Preparação, Embalamento) com validação de PIN Mestre.',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                      final actionButton = ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        ),
                        icon: const Icon(Icons.tune, size: 18),
                        label: Text(
                          'Gerenciar Setores',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                        ),
                        onPressed: () => MasterCategoriesManageDialog.show(context),
                      );

                      if (stackVertically) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            infoRow,
                            const SizedBox(height: 12),
                            actionButton,
                          ],
                        );
                      }

                      return Row(
                        children: [
                          Expanded(child: infoRow),
                          const SizedBox(width: 14),
                          actionButton,
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),

                // Formulário de Cadastro de Novo PIN (Responsivo)
                Container(
                  padding: EdgeInsets.all(isMobile ? 14 : 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Cadastrar Novo Operador / PIN Autorizado',
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 14),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final isCompact = constraints.maxWidth < 460;
                          final nameField = TextField(
                            controller: _nameController,
                            decoration: const InputDecoration(
                              labelText: 'Nome do Operador ou Setor',
                              hintText: 'Ex: Tomas (Supervisor), Roberto (Monitor)',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          );
                          final pinField = TextField(
                            controller: _pinController,
                            keyboardType: TextInputType.number,
                            maxLength: 4,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            decoration: const InputDecoration(
                              labelText: 'PIN (4 dígitos)',
                              hintText: 'Ex: 4 dígitos',
                              counterText: '',
                              prefixIcon: Icon(Icons.pin_outlined),
                            ),
                          );
                          if (isCompact) {
                            return Column(
                              children: [
                                nameField,
                                const SizedBox(height: 10),
                                pinField,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: nameField),
                              const SizedBox(width: 12),
                              Expanded(flex: 2, child: pinField),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Autorização por Setor (selecione um ou mais setores, ou Mestre):',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      StreamBuilder<List<MasterCategoryModel>>(
                        stream: InventoryService.instance.streamMasterCategories(),
                        builder: (context, snapshot) {
                          final masterCats = snapshot.data ?? InventoryService.instance.masterCategories;

                          return _buildSectorSelector(
                            selectedSectors: _selectedMasterCategories,
                            masterCats: masterCats,
                            isMobile: isMobile,
                            onToggle: (sectorId, selected) {
                              setState(() {
                                _toggleSectorSelection(_selectedMasterCategories, sectorId, selected);
                              });
                            },
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      Align(
                        alignment: isMobile ? Alignment.center : Alignment.centerRight,
                        child: SizedBox(
                          width: isMobile ? double.infinity : null,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                            ),
                            icon: _isCreating
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white),
                                  )
                                : const Icon(Icons.add_moderator),
                            label: Text(
                              _isCreating ? 'Salvando...' : 'Cadastrar PIN',
                              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                            ),
                            onPressed: _isCreating ? null : _handleCreatePin,
                          ),
                        ),
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _errorMessage!,
                          style: GoogleFonts.inter(fontSize: 12, color: AppColors.stockZero),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Lista de PINs Cadastrados (Responsiva sem corte de badges)
                Container(
                  padding: EdgeInsets.all(isMobile ? 14 : 20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'PINs Autorizados Atualmente:',
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      StreamBuilder<List<OperatorPinModel>>(
                        stream: InventoryService.instance.streamOperatorPins(),
                        builder: (context, snapshot) {
                          final pins = snapshot.data ?? [];
                          if (pins.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(
                                child: Text('Nenhum PIN cadastrado.'),
                              ),
                            );
                          }

                          return ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: pins.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, color: AppColors.border),
                            itemBuilder: (context, index) {
                              final p = pins[index];
                              final sectors = p.masterCategories;
                              final allMasterCats = InventoryService.instance.masterCategories;

                              Color avatarColor;
                              Color avatarBg;
                              if (p.isMasterPin) {
                                avatarColor = const Color(0xFF7C3AED);
                                avatarBg = const Color(0xFFEDE9FE);
                              } else if (sectors.length == 1) {
                                final mc = allMasterCats.firstWhere(
                                  (m) => m.id.toLowerCase() == sectors.first,
                                  orElse: () => MasterCategoryModel(
                                    id: sectors.first,
                                    name: OperatorPinModel.resolveSectorLabel(sectors.first),
                                  ),
                                );
                                avatarColor = mc.color;
                                avatarBg = mc.color.withValues(alpha: 0.12);
                              } else {
                                avatarColor = AppColors.primary;
                                avatarBg = AppColors.primaryContainer;
                              }

                              final sectorBadges = p.isMasterPin
                                  ? [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFEDE9FE),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                              color: const Color(0xFF7C3AED).withValues(alpha: 0.3)),
                                        ),
                                        child: Text(
                                          p.masterCategoryLabel,
                                          style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: const Color(0xFF7C3AED),
                                          ),
                                        ),
                                      ),
                                    ]
                                  : sectors.map((sectorId) {
                                      final mc = allMasterCats.firstWhere(
                                        (m) => m.id.toLowerCase() == sectorId,
                                        orElse: () => MasterCategoryModel(
                                          id: sectorId,
                                          name: OperatorPinModel.resolveSectorLabel(sectorId),
                                        ),
                                      );
                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: mc.color.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                              color: mc.color.withValues(alpha: 0.3)),
                                        ),
                                        child: Text(
                                          mc.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: mc.color,
                                          ),
                                        ),
                                      );
                                    }).toList();

                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: avatarBg,
                                      child: Icon(Icons.vpn_key, size: 17, color: avatarColor),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                p.name,
                                                style: GoogleFonts.inter(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              ...sectorBadges,
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'PIN: ${p.pin} • Autorizado para modificações em: ${p.masterCategoryLabel}',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.all(6),
                                          constraints: const BoxConstraints(),
                                          icon: const Icon(Icons.edit_outlined,
                                              size: 20, color: AppColors.primary),
                                          tooltip: 'Editar nome, PIN ou setores',
                                          onPressed: () => _openEditPinDialog(p),
                                        ),
                                        const SizedBox(width: 4),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.all(6),
                                          constraints: const BoxConstraints(),
                                          icon: const Icon(Icons.delete_outline,
                                              size: 20, color: AppColors.stockZero),
                                          tooltip: 'Revogar este PIN',
                                          onPressed: () => _handleDeletePin(p),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
