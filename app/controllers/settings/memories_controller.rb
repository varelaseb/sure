class Settings::MemoriesController < ApplicationController
  layout "settings"

  def show
    @memory = Assistant::Memory.new(Current.user)
  end

  def update
    @memory = Assistant::Memory.new(Current.user)

    if @memory.update(memory_params)
      redirect_to settings_memory_path, notice: t(".success")
    else
      render :show, status: :unprocessable_entity
    end
  end

  private
    def memory_params
      params.require(:memory).permit(*Assistant::Memory::DOCUMENTS)
    end
end
